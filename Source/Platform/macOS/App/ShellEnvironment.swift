// Copyright (C) 2026 Stanislav Yaglo
// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

// ShellEnvironment.swift — the shell a spawned session starts.
//
// Core resolves a window's shell from `$SHELL` first and the account record
// second. A process launched from a shell inherits that shell's `$SHELL`, which
// is the user's choice. A process launched from the Dock, Finder or `open` does
// not: LaunchServices hands it an environment the user never wrote, and on a
// managed Mac that environment can name a shell the account does not use.
//
// The consequence was two shells in one app. A window with nothing to inherit
// runs `login -pf`, which execs the account's shell and ignores `$SHELL`; a tab
// that inherits a directory runs `login -pfl` and re-execs `$SHELL`, as does
// every split. So the first window opened zsh and the next tab opened bash.
//
// Terminal.app reads the account record and nothing else. This file does the
// same for a LaunchServices launch, and leaves a launch from a shell alone.
@objc(UBShellEnvironment)
final class ShellEnvironment: NSObject {
    /// Exports the account's shell as `SHELL` when the app was not launched
    /// from a shell.
    ///
    /// Sets the variable on the app's own process, which is what Core's
    /// resolver reads and what the PTY layer copies into each child: the shell
    /// that starts and the `SHELL` that programs inside it read agree.
    @objc
    static func exportIfNeeded() {
        let inherited = getenv("SHELL").map { String(cString: $0) }
        switch plan(launchedByLaunchServices: getppid() == 1, inheritedShell: inherited, accountShell: accountShell()) {
        case .keepInherited:
            return
        case .setAccountShell(let shell):
            setenv("SHELL", shell, 1)
        }
    }

    /// What `exportIfNeeded` will do, as a value.
    ///
    /// Split out because the branch that matters cannot be reached by a
    /// harness: anything that launches the app is a process with a `$SHELL` of
    /// its own, so the app is never launchd's child under test.
    enum Plan: Equatable {
        case keepInherited
        case setAccountShell(String)
    }

    /// - Parameters:
    ///   - launchedByLaunchServices: Whether the parent is launchd, as it is for
    ///     the Dock, Finder, `open` and a login item.
    ///   - inheritedShell: `SHELL` as the process received it, or nil.
    ///   - accountShell: The account record's shell, or nil when it does not
    ///     resolve.
    /// - Returns: The action to take.
    static func plan(launchedByLaunchServices: Bool, inheritedShell: String?, accountShell: String?) -> Plan {
        // A shell's `$SHELL` is the user's own, even one naming a shell the
        // account does not use: that is how a shell is tried out.
        guard launchedByLaunchServices else {
            return .keepInherited
        }
        // Without an account answer the inherited value is the best one left,
        // and Core falls back further when that is empty too.
        guard let accountShell, !accountShell.isEmpty else {
            return .keepInherited
        }
        return inheritedShell == accountShell ? .keepInherited : .setAccountShell(accountShell)
    }

    /// The account record's shell: what `login -pf` would exec.
    ///
    /// - Returns: `pw_shell` for the current user, or nil when it is unset.
    static func accountShell() -> String? {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell, shell.pointee != 0 else {
            return nil
        }
        return String(cString: shell)
    }
}
