import Darwin
import Foundation

/// Reads processes through libproc, as the engine does, but only for the processes the
/// caller cannot read: those not owned by the caller. Root can read all of them. Run by
/// anyone else it returns what that user can read, which tests use.
public enum HelperProcessReader {
    public static func otherProcesses(excludingUID uid: uid_t) -> [HelperProcess] {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let numer = UInt64(max(timebase.numer, 1)), denom = UInt64(max(timebase.denom, 1))
        let wanted = Int(proc_listallpids(nil, 0))
        var pids = [pid_t](repeating: 0, count: wanted + 256)
        let listed = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        var out: [HelperProcess] = []
        for pid in pids.prefix(max(listed, 0)) where pid > 0 {
            guard out.count < HelperProtocol.maxProcesses else { break }
            var info = proc_bsdinfo()
            let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize, info.pbi_uid != uid else { continue }
            var usage = rusage_info_v6()
            let ok = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard ok == 0 else { continue }
            var task = proc_taskinfo()
            let taskSize = Int32(MemoryLayout<proc_taskinfo>.size)
            let threads = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, taskSize) == taskSize ? Int(task.pti_threadnum) : 0
            var name = string(info.pbi_name)
            if name.isEmpty { name = string(info.pbi_comm) }
            var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let path = pathLength > 0 ? String(decoding: pathBuffer.prefix(Int(pathLength)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
            let cpu = (usage.ri_user_time &+ usage.ri_system_time).multipliedReportingOverflow(by: numer)
            out.append(HelperProcess(
                pid: pid, parentPid: Int32(info.pbi_ppid), uid: info.pbi_uid,
                startMicroseconds: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec,
                name: name, path: path,
                cpuTimeNanoseconds: cpu.overflow ? UInt64.max / denom : cpu.partialValue / denom,
                footprintBytes: usage.ri_phys_footprint,
                diskBytesRead: usage.ri_diskio_bytesread, diskBytesWritten: usage.ri_diskio_byteswritten,
                energyNanojoules: usage.ri_energy_nj, wakeups: usage.ri_pkg_idle_wkups &+ usage.ri_interrupt_wkups,
                threadCount: threads, workingDirectory: workingDirectory(pid)))
        }
        return out
    }

    static func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    /// Listening sockets of processes not owned by `uid`.
    public static func otherListeningPorts(excludingUID uid: uid_t, includeUDP: Bool) -> [HelperListeningSocket] {
        ListeningSocketReader.sockets(includeUDP: includeUDP) { pid in ListeningSocketReader.ownerUID(pid).map { $0 != uid } ?? false }
    }

    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    /// The answer to a request that passed validation.
    public static func answer(_ request: HelperRequest, helperVersion: String,
                              read: (uid_t) -> [HelperProcess] = otherProcesses(excludingUID:),
                              readPorts: (uid_t, Bool) -> [HelperListeningSocket] = otherListeningPorts(excludingUID:includeUDP:),
                              network: HelperNetworkAccount? = nil) -> HelperResponse {
        switch request.operation {
        case .hello:
            return HelperResponse(id: request.id, helperVersion: helperVersion)
        case .otherProcesses:
            var now = timeval()
            gettimeofday(&now, nil)
            let taken = UInt64(now.tv_sec) * 1_000_000 + UInt64(now.tv_usec)
            return HelperResponse(id: request.id, helperVersion: helperVersion,
                                  processes: read(request.callerUID ?? 0), takenAtMicroseconds: taken)
        case .otherListeningPorts:
            return HelperResponse(id: request.id, helperVersion: helperVersion,
                                  sockets: Array(readPorts(request.callerUID ?? 0, request.includeUDP ?? false).prefix(HelperProtocol.maxSockets)))
        case .otherNetwork:
            guard let network else { return HelperResponse(id: request.id, error: "network counting is not running", helperVersion: helperVersion) }
            let now = HelperNetworkAccount.microsecondsNow()
            switch network.read(excludingUID: request.callerUID ?? 0, now: now) {
            case .failure(let failure):
                return HelperResponse(id: request.id, error: "network statistics: \(failure)", helperVersion: helperVersion)
            case .success(let rows):
                return HelperResponse(id: request.id, helperVersion: helperVersion, takenAtMicroseconds: now,
                                      network: rows, networkSinceMicroseconds: network.sinceMicroseconds)
            }
        }
    }
}
