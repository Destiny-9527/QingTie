"""使用独立 HFS+ 测试卷跨越图片容量阈值，无需填充系统盘。"""
import subprocess
import tempfile
from pathlib import Path

project = Path(__file__).resolve().parents[2]


def run(*args):
    subprocess.run(args, cwd=project, check=True)


with tempfile.TemporaryDirectory(prefix="qt-space-") as temp:
    root = Path(temp)
    check = root / "check"
    image = root / "test.sparseimage"
    mount = root / "volume"
    mount.mkdir()
    run("swiftc", "-parse-as-library", "Sources/History.swift", "Tests/Storage/Space.swift", "-o", check)
    run("hdiutil", "create", "-size", "270m", "-fs", "HFS+", "-type", "SPARSE",
        "-layout", "NONE", "-volname", "QingTie-Test", image)
    run("hdiutil", "attach", image, "-nobrowse", "-noautoopen", "-mountpoint", mount)
    try:
        run(check, mount)
    finally:
        run("hdiutil", "detach", mount)
