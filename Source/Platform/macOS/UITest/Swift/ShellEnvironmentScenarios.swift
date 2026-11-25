// Copyright (C) 2026 Stanislav Yaglo
// SPDX-License-Identifier: Apache-2.0

import AppKit
import UbiquittyKit

// ShellEnvironmentScenarios.swift — which shell a LaunchServices launch starts.
//
// The harness launches the app from a shell, so the app is never launchd's
// child here and the export correctly declines. The decision is driven with
// supplied inputs instead; the export is the one untested line.

/// Registers the shell-environment scenarios with the UI-test runner.
///
/// A scenario is a C function pointer, so each closure below carries no
/// context.
enum ShellEnvironmentScenarios {
    /// Registers every scenario in this file.
    static func register() {
        UBUITestRegister("shell_from_launchd_yields_to_the_account") { context in
            guard let t = context else { return }
            MainActor.assumeIsolated {
                // The report this exists for: a Dock launch carrying bash for
                // an account whose shell is zsh.
                t.expect(
                    ShellEnvironment.plan(launchedByLaunchServices: true, inheritedShell: "/bin/bash", accountShell: "/bin/zsh")
                        == .setAccountShell("/bin/zsh"),
                    desc: "a LaunchServices launch replaces an inherited shell the account does not use"
                )
                t.expect(
                    ShellEnvironment.plan(launchedByLaunchServices: true, inheritedShell: nil, accountShell: "/bin/zsh")
                        == .setAccountShell("/bin/zsh"),
                    desc: "and supplies one when none is inherited"
                )
                t.expect(
                    ShellEnvironment.plan(launchedByLaunchServices: true, inheritedShell: "/bin/zsh", accountShell: "/bin/zsh")
                        == .keepInherited,
                    desc: "and leaves an agreeing one alone"
                )
            }
        }

        UBUITestRegister("shell_from_a_shell_is_the_users_choice") { context in
            guard let t = context else { return }
            MainActor.assumeIsolated {
                t.expect(
                    ShellEnvironment.plan(launchedByLaunchServices: false, inheritedShell: "/opt/homebrew/bin/fish", accountShell: "/bin/zsh")
                        == .keepInherited,
                    desc: "a launch from a shell keeps that shell's SHELL"
                )
                t.expect(
                    ShellEnvironment.plan(launchedByLaunchServices: true, inheritedShell: "/bin/bash", accountShell: nil)
                        == .keepInherited,
                    desc: "an account record with no shell keeps the inherited one"
                )
                t.expect(
                    ShellEnvironment.plan(launchedByLaunchServices: true, inheritedShell: "/bin/bash", accountShell: "")
                        == .keepInherited,
                    desc: "as does an empty one"
                )
            }
        }

        UBUITestRegister("shell_account_answer_is_the_one_login_uses") { context in
            guard let t = context else { return }
            MainActor.assumeIsolated {
                // Core's PAL reads the same record for its own fallback, so the
                // two answers must agree or the fix trades one mismatch for
                // another.
                var buffer = [CChar](repeating: 0, count: 1024)
                let length = Ubiquitty.PAL.systemLoginShellPath(&buffer, Int32(buffer.count))
                let pal = length > 0 ? String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
                t.expect(ShellEnvironment.accountShell() == pal, desc: "the account shell matches the PAL's systemLoginShellPath")
                t.expect(ShellEnvironment.accountShell()?.hasPrefix("/") ?? false, desc: "and is an absolute path")
            }
        }
    }
}
