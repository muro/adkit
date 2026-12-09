import Darwin
import Foundation

enum UpdateInstaller {
    static func install(_ staged: StagedUpdate, target: URL?) throws -> InstallOutcome {
        checkDiskAccessThread()
        let files = FileManager.default
        guard let target, target.isFileURL else { return .revealInFinder(staged.appURL) }
        let destination = target.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        let targetValues = try? destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard destination.pathExtension.lowercased() == "app",
              targetValues?.isDirectory == true, targetValues?.isSymbolicLink != true,
              files.isWritableFile(atPath: destination.path), files.isWritableFile(atPath: parent.path),
              files.isExecutableFile(atPath: "/usr/bin/ruby"),
              supportsBundleSwap(),
              (try? parent.resourceValues(forKeys: [.volumeSupportsSwapRenamingKey]))?.volumeSupportsSwapRenaming == true else {
            return .revealInFinder(staged.appURL)
        }

        // Keep each attempt isolated so stale work cannot block later updates.
        let work = parent.appendingPathComponent(".\(destination.lastPathComponent).update.\(UUID().uuidString)", isDirectory: true)
        if mkdir(work.path, 0o700) != 0 {
            switch errno {
            case EACCES, EPERM, EROFS: return .revealInFinder(staged.appURL)
            case EEXIST: throw AppUpdateError.installationAlreadyScheduled
            case let code: throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        }
        var handedOff = false
        defer { if !handedOff { try? files.removeItem(at: work) } }

        let candidate = work.appendingPathComponent("replacement.app", isDirectory: true)
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copy.arguments = ["--noqtn", staged.appURL.path, candidate.path]
        copy.standardInput = FileHandle.nullDevice
        copy.standardOutput = FileHandle.nullDevice
        copy.standardError = FileHandle.nullDevice
        try copy.run()
        copy.waitUntilExit()
        guard copy.terminationStatus == 0 else { throw POSIXError(.EIO) }

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        helper.arguments = [
            "/bin/sh", "-c", replacementScript, "panekit-update",
            String(getpid()), destination.path, work.path, staged.stagingDirectory.path, "/usr/bin/open",
        ]
        helper.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        handedOff = true
        return .relaunching
    }

    private static func supportsBundleSwap() -> Bool {
        let ruby = Process()
        ruby.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        ruby.arguments = ["--disable-gems", "-rfiddle", "-e", "Fiddle::Handle::DEFAULT[\"renamex_np\"]"]
        ruby.environment = ProcessInfo.processInfo.environment.filter { $0.key != "RUBYOPT" && $0.key != "RUBYLIB" }
        ruby.standardInput = FileHandle.nullDevice
        ruby.standardOutput = FileHandle.nullDevice
        ruby.standardError = FileHandle.nullDevice
        guard (try? ruby.run()) != nil else { return false }
        ruby.waitUntilExit()
        return ruby.terminationStatus == 0
    }

    // /bin/mv cannot exchange two non-empty directories. Use the system Ruby to call
    // renamex_np(RENAME_SWAP) after the app exits, keeping the old app at the candidate path.
    static let replacementScript = #"""
    pid=$1
    target=$2
    work=$3
    stage=$4
    launch=$5
    candidate="$work/replacement.app"
    work_parent=${work%/*}
    work_name=${work##*/}
    target_parent=${target%/*}
    case "$work_name" in
        ".${target##*/}.update."?*) [ "$work_parent" = "$target_parent" ] || exit 1 ;;
        *) exit 1 ;;
    esac

    swap_bundles() {
        /usr/bin/env -u RUBYOPT -u RUBYLIB /usr/bin/ruby --disable-gems -rfiddle -e '
            swap = Fiddle::Function.new(Fiddle::Handle::DEFAULT["renamex_np"],
                                        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT],
                                        Fiddle::TYPE_INT)
            exit(swap.call(ARGV[0], ARGV[1], 2).zero? ? 0 : 1)
        ' -- "$candidate" "$target"
    }

    waited=0
    while /bin/kill -0 "$pid" 2>/dev/null; do
        if [ "$waited" -ge 300 ]; then
            /bin/rm -rf -- "$work"
            exit 1
        fi
        /bin/sleep 0.2
        waited=$((waited + 1))
    done
    if swap_bundles; then
        if "$launch" -n "$target"; then
            /bin/rm -rf -- "$work"
            case "$stage" in
                /*/ADUpdate-????????-????-????-????-????????????) /bin/rm -rf -- "$stage" ;;
            esac
            exit 0
        fi
        # Keep the backup on disk if rollback fails.
        swap_bundles || exit 1
    fi
    /bin/rm -rf -- "$work"
    "$launch" -n "$target"
    exit 1
    """#
}
