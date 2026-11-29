import Foundation
import PillboxEngine

if CommandLine.arguments.count == 2,
   let event = HookEvent.from(payload: FileHandle.standardInput.readDataToEndOfFile(), source: CommandLine.arguments[1]) {
    HookSocket.send(event)
}
