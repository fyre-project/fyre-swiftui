# Contributing

## Report a bug or suggest something

Start a [discussion](https://github.com/fyre-project/fyre-swiftui/discussions). Look through the discussions and the [issues](https://github.com/fyre-project/fyre-swiftui/issues?q=is%3Aissue) first, and if one matches, add what you know there.

- **For a bug,** say which version of Fyre and which system you use, what you expected and what happened. The smallest VML page that shows it helps most.
- **For a security problem,** follow [SECURITY.md](SECURITY.md) instead.

The Fyre team opens the issue and links it to your discussion. We don't accept pull requests. If you have a fix in mind, describe it in the discussion.

**For whoever looks after this repository:** pull requests stay switched off for as long as a Mac of our own runs jobs. A pull request can change what a job does, so anybody's code would run on that Mac.

## Change the code

Write a failing test first, then the code that makes it pass. [AGENTS.md](AGENTS.md) explains how the code is organised and what a test has to look like.

`Tests/PublicAPI` lists everything that an app can use, one declaration in each line, and a test fails when that is no longer true. If you have changed it on purpose, `FYRE_WRITE_PUBLIC_API=1 swift test --filter PublicAPITests` writes the lists again. Commit them with your change, and read them: whatever is in there can only change with a new version.

## Checks

GitHub runs all of these once a day on the newest commit of `main`, and before a release. After a push it only runs the last two, which need no Mac. So run the others yourself before you push.

| Check | Command |
| --- | --- |
| Tests on macOS | `./scripts/test-simulators.sh macos` |
| Tests on macOS 26 | `swift test` on a Mac with macOS 26.6 or later and Xcode 27. Without Xcode 27: `./scripts/test-package.sh pack` on another Mac, then `./scripts/test-package.sh unpack` and `./scripts/test-package.sh run` there |
| Tests with the oldest Swift | `swift test`, with the oldest Xcode that the README names |
| Tests in a simulator | `./scripts/test-simulators.sh ios` (or `tvos`, `watchos`, `visionos`) |
| What is different on an iPad | `./scripts/test-simulators.sh ipados@oldest`, in a simulator with iPadOS 26 |
| The conformance kit | `./scripts/tck.sh run` |
| A release build for devices | `./scripts/build-devices.sh ios` (or `tvos`, `watchos`, `visionos`) |
| No warnings, nothing from SwiftLint, and no debug code or privacy framework in a release | `./scripts/audit-release.sh` |
| The Xcode project matches `project.yml` | `./scripts/xcode-project.sh --check` |
| Files from other repositories are unchanged | `./scripts/sync-crane-mock.sh --check` and `./scripts/tck.sh check` |
| The scripts | `shellcheck scripts/*.sh` |

- **While you work,** `swift test` and `./scripts/lint.sh` tell you most of it. `./scripts/lint.sh --fix` repairs most of what SwiftLint reports.
- **The conformance tests** use the fixtures in `Tests/FyreTCKTests/fyre-tck`. To try some that you are still writing, point `FYRE_TCK_DIR` at your checkout of the kit.
- **On the oldest systems that we support,** SwiftUI works differently in some places. `./scripts/test-simulators.sh ios@oldest` runs the tests there (or `ipados@oldest`, `tvos@oldest`, `watchos@oldest`, `visionos@oldest`). Get the system first, with the Xcode of its year: `DEVELOPER_DIR=/Applications/Xcode_26.app/Contents/Developer xcodebuild -downloadPlatform iOS -buildVersion 26.5`.
- **When a test fails,** its log and pictures of what it drew are in `.build/simulator-test-logs`, and those of the package in `.build/package-test-logs`. The logs of the conformance kit are next to them, in a folder that also has the name of its suite. GitHub attaches both to the run. Xcode opens the `.xcresult` files in them.
- **"Not run"** is what the time was too short for. It says nothing about the code. The page of a run on GitHub lists each part, with the time that it took. `./scripts/limit.sh` ends a part that hangs, so that the next ones still run.
- **Most jobs run on a Mac of our own,** one after the other. Macs of GitHub run the tests on macOS 26, and those with the first macOS 27 and Xcode 27. Each job first prints the versions that it has.
- **When GitHub has no free Mac,** it cancels a job after 25 minutes. The Retry workflow then starts it again, up to 25 times. It does the same when a Mac loses its connection. A job in which a step has failed is not run again by itself.
- **To run everything on GitHub now,** use `gh workflow run tests.yml`, with `--ref BRANCH` for another branch.
- **Speed is not checked in these jobs,** because other work can share the processors of their Macs. Run `./scripts/benchmark.sh` when you change the parser or the way updates reach the screen.

## What is tested where

| System | Tests | When |
| --- | --- | --- |
| macOS 27, with the newest Xcode | Those of the package and of the showcase app | Once a day |
| macOS 27.0, with Xcode 27.0 | Those of the package | Once a day |
| macOS 26 | Those of the package | Once a day |
| iOS, tvOS, watchOS and visionOS 27, in simulators | Those of the showcase app, and on an iPhone also its UI tests | Once a day |
| iPadOS 26, in a simulator | Those of the showcase app about what is different on an iPad | Once a day |
| iOS, tvOS, watchOS and visionOS 26, in simulators | The same as with version 27 | Before a release, on your own Mac |

## Files you should not edit by hand

| Files | Where they come from | How to change them |
| --- | --- | --- |
| `Vendor` | A commit of [crane-mock](https://github.com/fyre-project/crane-mock) | `./scripts/sync-crane-mock.sh --update` takes the newest one |
| `Tests/FyreTCKTests/fyre-tck` | A commit of [fyre-tck](https://github.com/fyre-project/fyre-tck) | Change the commit in `scripts/tck.sh`, then `./scripts/tck.sh sync` |
| `Example/FyreShowcase/FyreShowcase.xcodeproj` | `project.yml` in the same folder | Change `project.yml`, then `./scripts/xcode-project.sh` |

## Release a version

1. Run `./scripts/benchmark.sh` on a Mac that has nothing else to do.
2. Run `./scripts/test-simulators.sh ios@oldest tvos@oldest watchos@oldest visionos@oldest` on your own Mac. The daily run has none of these systems but iPadOS 26.
3. In `CHANGELOG.md`, give the `Unreleased` section the version and the date: `## 0.1.0 (2027-01-31)`. Its notes are grouped as New, Breaking, Performance, Correctness and Fixes. In the README, name the version in the quick start, in place of the branch, and choose **Up to Next Minor Version**. Merge both into `main`.
4. Run `gh workflow run release.yml -f version=0.1.0`. This runs every check on `main` again. If they pass, it makes the tag and a GitHub release with that section of the changelog.
