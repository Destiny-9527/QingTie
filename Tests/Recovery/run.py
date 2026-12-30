"""用独立的测试应用和标记目录做进程级验证，无需注册登录项。"""
import plistlib
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path

def wait_for(predicate, seconds=15):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if predicate():
            return
        time.sleep(.1)
    raise TimeoutError("未观察到预期的进程状态")

def run(*args):
    subprocess.run(args, check=True)

with tempfile.TemporaryDirectory(prefix="qt-probe-") as directory:
    root = Path(directory)
    bundle = root / "Fixture.app"
    binaries = bundle / "Contents/MacOS"
    binaries.mkdir(parents=True)
    bundle_id = "local.qingtie.probe." + uuid.uuid4().hex
    (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=bundle_id, CFBundleExecutable="Fixture",
        CFBundlePackageType="APPL", LSUIElement=True, CFBundleVersion="1")))
    original = Path("Helper/RecoveryState.swift").read_text()
    begin = original.index("static var root:")
    end = original.index("static var marker:")
    state = root / "RecoveryState.swift"
    state.write_text(original[:begin].replace("local.qingtie.clipboard", bundle_id) +
                     'static let root = URL(fileURLWithPath: "' + str(root) + '")\n    ' + original[end:])
    if "--smoke" in sys.argv:
        state.write_text(state.read_text().replace('Bundle.main.bundleIdentifier == id + ".preview"', "true"))
        probe = root / "Smoke"
        import platform
        target = platform.machine() + "-apple-macosx15.0"
        run("bash", "Vendor/ToolLink/Tools/build-library.sh", root, target)
        run("swiftc", "-D", "TESTING", "-target", target, "-I", root, "-L", root, "-lToolLinkKit",
            "-parse-as-library", "Tests/Recovery/Smoke.swift",
            *sorted(Path("Sources").glob("*.swift")), state, "-o", probe)
        run(probe)
        sys.exit(0)
    main = binaries / "Fixture"
    runner = binaries / "QingTieRecovery"
    run("swiftc", "-parse-as-library", "Tests/Recovery/Fixture.swift", "Sources/History.swift", state, "-o", main)
    run("swiftc", "-parse-as-library", "Helper/Main.swift", state, "-o", runner)
    run("codesign", "--force", "--sign", "-", runner)
    run("codesign", "--force", "--sign", "-", bundle)
    with subprocess.Popen([main]) as fixture, subprocess.Popen([runner]) as agent:
        try:
            wait_for(lambda: (root / "initial").is_file())
            assert int((root / "initial").read_text()) == fixture.pid
            time.sleep(4)
            assert agent.poll() is None and fixture.poll() is None
            start = time.monotonic()
            fixture.kill()
            fixture.wait()
            wait_for(lambda: (root / "recovered").is_file())
            new_pid = int((root / "recovered").read_text())
            assert new_pid != fixture.pid and agent.poll() is None
            print("通过  测试进程被结束后，助手重新拉起并从原库读取历史，耗时 %.1f 秒" % (time.monotonic()-start))
            (root / "quit").touch()
            wait_for(lambda: not (root / "session").exists())
            time.sleep(8)
            assert not (root / "session").exists() and int((root / "recovered").read_text()) == new_pid
            print("通过  正常退出后保持关闭")
        finally:
            agent.terminate()
            (root / "quit").touch()
            if fixture.poll() is None:
                fixture.terminate()
