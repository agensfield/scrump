import Foundation

@_silgen_name("responsibility_spawnattrs_setdisclaim")
private func setDisclaim(_ attributes: UnsafeMutablePointer<posix_spawnattr_t?>, _ disclaim: Int32) -> Int32

/// macOS normally charges a command-line tool's Photos access to the app that started it, such as a terminal or
/// an editor. That app may have no permission text, and then macOS refuses without asking. Restarting once with
/// this flag makes scrump answer for itself, so the prompt says "scrump" and other tools gain nothing from it.
/// The call is private but long-lived: LLDB, Qt Creator and osxphotos rely on it.
func becomeResponsible() {
    let mark = "SCRUMP_RESPONSIBLE"
    guard getenv(mark) == nil else { unsetenv(mark); return }
    guard let path = Bundle.main.executablePath else { return }
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC))
    guard setDisclaim(&attributes, 1) == 0 else { return }
    setenv(mark, "1", 1)
    let arguments = CommandLine.arguments.map { strdup($0) } + [nil]
    // With SETEXEC this replaces the process and only returns if it failed. Carrying on is then the best we can do.
    posix_spawn(nil, path, nil, &attributes, arguments, environ)
    unsetenv(mark)
}
