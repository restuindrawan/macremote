import Foundation

// A Mac that only tells what it would do, made of the parts the released companion is made of.
// The Android app's own connection code connects to it: see run.sh.
//
// Its options and most of its lines are those of `windows/companion/examples/pretend.rs`, so
// the same tests run against both:
//
//     id 7F0C…                    how phones recognize it, new on every start
//     ready 52341                 the port
//     phones: Pixel (connected)   after every change, or "phones: none"
//     pair 482 913 Pixel          asks whether this phone may pair
//     pair over                   the question is gone, answered or not
//     heard auth.hello            a phone sent this part of pairing or signing in
//     command navigation up       a phone's command, in the order they arrive (pings: "ping")
//     closed                      a connection is gone
//     done pairing off            an instruction was followed
//
// Instructions come from the standard input, and without input it quits:
//
//     y, n, expire                answers the question, or lets its time run out
//     pairing on, pairing off     whether new phones may pair
//     remove 1                    forgets the first phone in the list
//     drop                        closes every connection
//     silent, talk                stops answering, or starts again
//     wrong confirmation          misbehaves the next time it comes to that. Also: wrong proof, wrong id
//     repeat frame                sends a frame twice. Also: damaged frame, oversized frame
//     large frame                 sends nearly as much as a frame may hold
//     unknown event               sends an event and an answer no phone knows
//     permission off              as if the Mac didn't allow keys and clicks. Also: permission on
//     volume fixed                as if the output had no volume control. Also: volume adjustable
//     quit

setlinebuf(stdout)
// A phone that has gone must not take this program with it.
signal(SIGPIPE, SIG_IGN)

var port: UInt16 = 0
var name = "Stand-in Mac"
var approvalSeconds = 120.0
var arguments = CommandLine.arguments.dropFirst()
while let option = arguments.popFirst() {
    guard let value = arguments.popFirst() else { quit("Every option needs a value.") }
    switch option {
    case "--port":
        guard let number = UInt16(value) else { quit("\(value) isn’t a port.") }
        port = number
    case "--name":
        name = value
    case "--approval-seconds":
        guard let seconds = Double(value) else { quit("\(value) isn’t a number of seconds.") }
        approvalSeconds = seconds
    default:
        quit("Unknown option \(option).")
    }
}

let mac = StandInMac(name: name, approvalTime: .seconds(approvalSeconds))
try mac.start(port: port)

Task.detached {
    do {
        for try await line in FileHandle.standardInput.bytes.lines {
            if line == "quit" { break }
            await mac.follow(line)
        }
    } catch {
        quit("Can’t read instructions: \(error.localizedDescription)")
    }
    exit(0)
}
dispatchMain()

func quit(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("\(reason)\n".utf8))
    exit(2)
}
