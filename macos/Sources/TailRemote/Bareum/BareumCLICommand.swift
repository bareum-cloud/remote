import Foundation

enum BareumCLICommand: String, CaseIterable {
    case start, stop, url, status, update, display, direct, unpublish, wake, help
    case loginOff = "login-off"
    case longHelp = "--help"
    case shortHelp = "-h"

    enum Display: String, CaseIterable { case add, remove }
    enum Direct: String, CaseIterable {
        case on, off
        case rotateToken = "rotate-token"
    }

    static var paths: [[String]] {
        allCases.flatMap { command -> [[String]] in
            let children: [String]
            switch command {
            case .display: children = Display.allCases.map(\.rawValue)
            case .direct: children = Direct.allCases.map(\.rawValue)
            case .start, .stop, .url, .status, .update, .unpublish, .loginOff, .wake, .help, .longHelp, .shortHelp: children = []
            }
            return [[command.rawValue]] + children.map { [command.rawValue, $0] }
        }
    }
}
