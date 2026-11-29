import Foundation
import Testing
@testable import SightglassDeveloper

@Suite struct DeveloperMonitorFoldersTests {
    @Test func sameFoldersAgainChangeNothing() async {
        let monitor = DeveloperMonitor(configuration: DeveloperConfiguration(folders: ["/tmp/a"]))
        await monitor.setFolders(["/tmp/a"])
        #expect(await monitor.configuration.folders == ["/tmp/a"])
        await monitor.setFolders(["/tmp/a", "/tmp/b"])
        #expect(await monitor.configuration.folders == ["/tmp/a", "/tmp/b"])
    }
}
