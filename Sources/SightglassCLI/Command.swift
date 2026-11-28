import Foundation
import SightglassEngine

public enum SightglassCommand {
    public static func main() async {
        do {
            let arguments = try Arguments.parse(Array(CommandLine.arguments.dropFirst()))
            switch arguments.command {
            case .help: print(Arguments.usage)
            case .version: print("sightglass \(SightglassVersion.current)")
            case .vitals, .top, .ports:
                FileHandle.standardError.write(Data("sightglass: this command is not wired up yet\n".utf8))
                exit(70)
            }
        } catch let error as UsageError {
            FileHandle.standardError.write(Data("sightglass: \(error.message)\n\n\(Arguments.usage)\n".utf8))
            exit(64)
        } catch {
            FileHandle.standardError.write(Data("sightglass: \(error)\n".utf8))
            exit(1)
        }
    }
}
