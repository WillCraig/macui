import Foundation
import MacUIKit

@main
struct MacUIMain {
    static func main() async {
        let code = await MacUICLI.run(CommandLine.arguments)
        if code != 0 {
            exit(code)
        }
    }
}
