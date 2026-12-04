import Foundation

/// Text formatting shared by the command-line tool and the app, so both show
/// the same number the same way. No locale-dependent grouping: these are
/// short technical values.
public enum Format {
    public struct Quantity: Sendable, Equatable {
        public var value: String
        public var unit: String
        public init(value: String, unit: String) { self.value = value; self.unit = unit }
        public var text: String { "\(value) \(unit)" }
    }

    /// 0.234 -> "23", rounded half up; 0.004 -> "<1". The caller adds the percent sign.
    public static func percent(_ fraction: Double) -> String {
        fixed(fraction * 100, decimals: 0)
    }

    /// A CPU share in percent of its base: one decimal below 100 ("23.4"), whole from 100
    /// ("114"), "<0.1" for a trace. The app and the command-line tool both print it this way.
    public static func cpuPercent(_ share: Double) -> String {
        let percent = share * 100
        return fixed(percent, decimals: percent >= 99.95 ? 0 : 1)
    }

    /// `value` with `decimals` decimals, rounded half up. A positive value that would print as
    /// zero prints as "<1" or "<0.1": a measured non-zero reading never reads as zero.
    public static func fixed(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return "—" }
        let places = max(decimals, 0)
        let scale = pow(10, Double(places))
        let rounded = (value * scale).rounded() / scale
        if value > 0, rounded == 0 {
            return "<" + (places == 0 ? "1" : "0." + String(repeating: "0", count: places - 1) + "1")
        }
        return String(format: "%.\(places)f", rounded == 0 ? 0 : rounded)
    }

    /// Memory and storage, binary units to match Activity Monitor.
    public static func bytes(_ bytes: UInt64) -> Quantity {
        let b = Double(bytes)
        let kb = 1024.0, mb = kb * 1024, gb = mb * 1024, tb = gb * 1024
        // Each unit starts where the one below would round up to 1024 of itself: never "1024 MB".
        if b >= tb - gb / 2 { return Quantity(value: trimmed(b / tb), unit: "TB") }
        if b >= gb - mb / 2 { return Quantity(value: trimmed(b / gb), unit: "GB") }
        if b >= mb - kb / 2 { return Quantity(value: String(Int((b / mb).rounded())), unit: "MB") }
        if b >= kb { return Quantity(value: String(Int((b / kb).rounded())), unit: "KB") }
        return Quantity(value: String(bytes), unit: "B")
    }

    /// Storage capacity, decimal units as Finder reports them (1 GB = 10⁹ bytes).
    public static func diskBytes(_ bytes: UInt64) -> Quantity {
        let b = Double(bytes)
        // Each unit starts where the one below would round up to 1000 of itself: never "1000 MB".
        if b >= 999.5e9 { return Quantity(value: trimmed(b / 1e12), unit: "TB") }
        if b >= 999.5e6 { return Quantity(value: trimmed(b / 1e9), unit: "GB") }
        if b >= 999.5e3 { return Quantity(value: String(Int((b / 1e6).rounded())), unit: "MB") }
        if b >= 1e3 { return Quantity(value: String(Int((b / 1e3).rounded())), unit: "KB") }
        return Quantity(value: String(bytes), unit: "B")
    }

    /// Throughput, decimal units as network tools report them: whole KB/s from 10 KB/s, one
    /// decimal below, and "<0.1 KB/s" for a trickle, never "0 KB/s" for a non-zero rate.
    public static func rate(bytesPerSecond: Double) -> Quantity {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 0 else { return Quantity(value: "—", unit: "") }
        // Each unit starts where the one below would round up to 1000 of itself: never "1000 KB/s".
        if bytesPerSecond >= 999.5e6 { return Quantity(value: trimmed(bytesPerSecond / 1e9), unit: "GB/s") }
        if bytesPerSecond >= 999.5e3 { return Quantity(value: trimmed(bytesPerSecond / 1e6), unit: "MB/s") }
        let kb = bytesPerSecond / 1e3
        if kb >= 9.95 { return Quantity(value: String(Int(kb.rounded())), unit: "KB/s") }
        let text = fixed(kb, decimals: 1)
        return Quantity(value: text.hasSuffix(".0") ? String(text.dropLast(2)) : text, unit: "KB/s")
    }

    /// Megabytes per second with one decimal, for fixed-width places.
    public static func megabytesPerSecond(_ bytesPerSecond: Double) -> String {
        let v = bytesPerSecond / 1e6
        // From 99.95 one decimal would print "100.0", one character wider than the place allows.
        return v >= 99.95 ? String(Int(v.rounded())) : String(format: "%.1f", v)
    }

    /// 18_600 -> "5 h 10 m". Two units at most.
    public static func duration(seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        // Clamped before converting: a finite value past Int's range would trap. 1e15 s is
        // over 30 million years, and exact in a Double.
        let total = Int(min(seconds, 1e15).rounded())
        let d = total / 86_400, h = (total % 86_400) / 3_600, m = (total % 3_600) / 60, s = total % 60
        // A zero second unit is left out: "5 h", not "5 h 0 m".
        if d > 0 { return h > 0 ? "\(d) d \(h) h" : "\(d) d" }
        if h > 0 { return m > 0 ? "\(h) h \(m) m" : "\(h) h" }
        if m > 0 { return "\(m) m" }
        return "\(s) s"
    }

    /// One decimal below 100, none from 100 up, and no trailing ".0".
    public static func trimmed(_ value: Double) -> String {
        if value >= 100 { return String(Int(value.rounded())) }
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    /// Power: one decimal in watts from 1 W, whole milliwatts below (a busy efficiency core
    /// draws a few hundredths of a watt, which one decimal would round to a false 0.0 W).
    public static func power(_ watts: Double) -> Quantity {
        guard watts.isFinite, watts >= 0 else { return Quantity(value: "—", unit: "") }
        if watts >= 99.95 { return Quantity(value: String(Int(watts.rounded())), unit: "W") }   // never "100.0 W"
        if watts >= 0.9995 { return Quantity(value: String(format: "%.1f", watts), unit: "W") }
        return Quantity(value: fixed(watts * 1000, decimals: 0), unit: "mW")
    }

    /// Watts as a bare number: one decimal from 0.1 W, two below ("0.03"), "<0.01" for less.
    public static func watts(_ watts: Double) -> String {
        guard watts.isFinite else { return "—" }
        return watts >= 0.095 || watts <= 0 ? fixed(watts, decimals: 1) : fixed(watts, decimals: 2)
    }

    /// 1820 -> "1,820".
    public static func grouped(_ value: Int) -> String {
        var digits = String(abs(value))
        var out = ""
        while digits.count > 3 {
            out = "," + digits.suffix(3) + out
            digits.removeLast(3)
        }
        return (value < 0 ? "-" : "") + digits + out
    }
}

/// How every `sightglass` command reports a bad invocation: the problem in one line and where
/// the help is, never the whole usage text (exit status 64).
public enum CLIUsage {
    public static func error(_ message: String, command: String?) -> String {
        let name = command.map { "sightglass \($0)" } ?? "sightglass"
        return "\(name): \(message)\nSee `\(name) --help`.\n"
    }
}

extension CLIUsage {
    /// Nil when `path` (with `~` expanded) is an existing folder; otherwise the one-line problem.
    public static func folderProblem(_ flag: String, _ path: String) -> String? {
        var isDirectory: ObjCBool = false
        let expanded = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory) else { return "\(flag): no folder at \(path)" }
        return isDirectory.boolValue ? nil : "\(flag): \(path) is a file, not a folder"
    }
}

extension CLIUsage {
    /// `text` with the home folder written as `~`, so help and paths never print the account name.
    public static func tilde(_ text: String) -> String {
        let home = NSHomeDirectory()
        guard home.count > 1 else { return text }
        return text.replacingOccurrences(of: home, with: "~")
    }

    /// One subcommand's help, cut from the help its family shares: its usage line, its own
    /// summary line, the options that apply to it and the closing notes.
    ///
    /// An option whose summary starts with a subcommand's name and a colon ("quality: …", or
    /// "net quality: …; net verify: …") applies only to the subcommands it names; that prefix is
    /// dropped. `command` is how it is typed ("net apps", "why"); `siblings` are the last words
    /// of every subcommand in the family, so only those count as scopes.
    public static func subcommandHelp(_ shared: String, command: String, siblings: [String]) -> String {
        let words = command.split(separator: " ").map(String.init)
        let name = words.last ?? command
        let lines = shared.components(separatedBy: "\n")
        var out: [String] = []

        // Usage: the family's line for this command, or a plain one.
        let usage = lines.first { $0.contains("sightglass \(command) ") || $0.hasSuffix("sightglass \(command)") }
            .map { $0.replacingOccurrences(of: "Usage:", with: "").trimmingCharacters(in: .whitespaces) }
        out.append("Usage: " + (usage ?? "sightglass \(command) [options]"))

        // Its summary line ("  net apps   By app…").
        if let line = lines.first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(command + " ") && $0.hasPrefix("  ") }) {
            out.append("")
            out.append("  " + line.trimmingCharacters(in: .whitespaces).dropFirst(command.count).trimmingCharacters(in: .whitespaces))
        }

        // Options, kept or dropped with their continuation lines.
        var options: [String] = []
        var keeping = false
        var notes: [String] = []
        var afterOptions = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("  ") && trimmed.hasPrefix("-") {
                afterOptions = true
                guard let kept = scoped(line, name: name, siblings: siblings, family: words.dropLast().joined(separator: " ")) else { keeping = false; continue }
                keeping = true
                options.append(kept)
            } else if line.hasPrefix("    ") && !trimmed.isEmpty && keeping {
                options.append(line)
            } else if afterOptions && !line.hasPrefix(" ") {
                keeping = false
                notes.append(line)
            }
        }
        if !options.isEmpty { out += ["", "Options:"] + options }
        while notes.first?.isEmpty == true { notes.removeFirst() }
        while notes.last?.isEmpty == true { notes.removeLast() }
        if !notes.isEmpty { out += [""] + notes }
        return out.joined(separator: "\n")
    }

    /// The option line for `name`, or nil when its summary is scoped to other subcommands only.
    static func scoped(_ line: String, name: String, siblings: [String], family: String) -> String? {
        // The summary starts at the first word after the flag and its value placeholders.
        var start = line.index(line.startIndex, offsetBy: 2)
        while start < line.endIndex, line[start] == "-" || line[start] == "<" || line[start] == "[" {
            start = line[start...].firstIndex(of: " ") ?? line.endIndex
            while start < line.endIndex, line[start] == " " { start = line.index(after: start) }
        }
        guard start < line.endIndex else { return line }
        let prefix = String(line[..<start])
        let summary = String(line[start...])
        let segments = summary.components(separatedBy: "; ")
        func scope(_ segment: String) -> (String, String)? {
            var s = Substring(segment)
            if !family.isEmpty, s.hasPrefix(family + " ") { s = s.dropFirst(family.count + 1) }
            guard let colon = s.firstIndex(of: ":") else { return nil }
            let word = String(s[..<colon])
            guard siblings.contains(word) else { return nil }
            return (word, s[s.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        guard scope(segments[0]) != nil else { return line }
        // "; " inside a scoped part ("(default 1; the app uses 5)") does not start a new scope.
        var parts: [String] = []
        for segment in segments {
            if scope(segment) == nil, !parts.isEmpty { parts[parts.count - 1] += "; " + segment } else { parts.append(segment) }
        }
        let mine = parts.compactMap(scope).filter { $0.0 == name }.map(\.1)
        guard !mine.isEmpty else { return nil }
        let text = mine.joined(separator: "; ")
        return prefix + text.prefix(1).uppercased() + text.dropFirst()
    }
}
