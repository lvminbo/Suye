#!/usr/bin/env python3
"""Rebuild and install SUYE for local development, preserving browser data."""
import argparse
import ctypes
import fcntl
import os
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_ID = 'app.pace.browser'
CODESIGN = '/usr/bin/codesign'
RENAME_SWAP = 0x00000002
RENAME_EXCL = 0x00000004
QUIT_WAIT_SECONDS = 120

QUIT_SOURCE = '''
ObjC.import('AppKit');
function run(args) {
    const apps = $.NSWorkspace.sharedWorkspace.runningApplications;
    const target = ObjC.unwrap($.NSURL.fileURLWithPath(args[0]).URLByResolvingSymlinksInPath.path);
    const same = [];
    for (let i = 0; i < apps.count; i++) {
        const app = apps.objectAtIndex(i);
        if (ObjC.unwrap(app.bundleIdentifier) !== args[2] || app.isTerminated) continue;
        const path = ObjC.unwrap(app.bundleURL.URLByResolvingSymlinksInPath.path);
        if (path === target) same.push(app);
        else if (args[1] === 'launch') return '请先正常退出正在运行的另一份 Suye：' + path;
    }
    function waitForExit(deadline) {
        while (same.some(app => !app.isTerminated) && Date.now() < deadline) {
            $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.2));
        }
        return same.every(app => app.isTerminated);
    }
    same.forEach(app => { app.terminate; });
    const start = Date.now();
    if (waitForExit(start + 2000)) return;
    for (const app of same) {
        if (!app.isTerminated) app.activateWithOptions($.NSApplicationActivateAllWindows);
    }
    console.log('正在等待 Suye 退出。请在 Suye 中处理确认窗口。若没有弹窗，可按 ⌘Q 正常退出，脚本会继续等待。');
    if (!waitForExit(start + Number(args[3]) * 1000)) {
        return '等待 Suye 退出超时。请在 Suye 中处理确认窗口，用 ⌘Q 正常退出后重试。';
    }
}
'''


def installed_bundle(path):
    if path.is_symlink():
        raise ValueError(f'应用路径是符号链接，请指定实际应用：{path}')
    if not path.exists():
        return False
    try:
        info = plistlib.loads((path / 'Contents/Info.plist').read_bytes())
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        raise ValueError(f'无法读取应用标识：{path}') from error
    if not isinstance(info, dict) or info.get('CFBundleIdentifier') != BUNDLE_ID or 'LSEnvironment' in info:
        raise ValueError(f'目标处有其他应用或 QA 应用：{path}')
    return True


def install_path(explicit, home, system_applications=Path('/Applications')):
    if explicit is None:
        applications = home / 'Applications'
        existing = []
        for directory in (applications, system_applications):
            try:
                paths = list(directory.iterdir())
            except (FileNotFoundError, NotADirectoryError):
                continue
            for path in paths:
                if path.name.casefold() not in ('suye.app', 'pace.app'):
                    continue
                try:
                    if installed_bundle(path):
                        existing.append(path)
                except ValueError:
                    # A same-named foreign bundle is never a replacement target.
                    continue
        if len(existing) > 1:
            raise ValueError('找到多个 SUYE 安装，请用 --app 指定目标：\n' + '\n'.join(sorted(map(str, existing))))
        explicit = existing[0] if existing else applications / 'SUYE.app'
    path = explicit.expanduser().absolute()
    if path.suffix != '.app':
        raise ValueError('安装路径必须以 .app 结尾。')
    return path.parent.resolve() / path.name


def designated_requirement(app):
    result = subprocess.run([CODESIGN, '--display', '-r', '-', str(app)],
                            capture_output=True, text=True, check=True)
    for line in (result.stdout + '\n' + result.stderr).splitlines():
        if line.startswith('designated => '):
            return line.removeprefix('designated => ')
    raise ValueError(f'无法读取旧版的签名要求：{app}')


def verify_candidate(candidate, existing):
    if not installed_bundle(candidate) or not os.access(candidate / 'Contents/MacOS/SUYE', os.X_OK):
        raise ValueError('构建未生成可执行的正式标识应用。')
    command = [CODESIGN, '--verify', '--deep', '--strict']
    if existing is not None:
        command.extend(['--test-requirement', '=' + designated_requirement(existing)])
    try:
        subprocess.run([*command, str(candidate)], check=True)
    except subprocess.CalledProcessError as error:
        raise ValueError('新版签名校验失败。重装现有副本时，请使用与原安装兼容的签名身份。') from error


def bundled_processes(app):
    libproc = ctypes.CDLL('/usr/lib/libproc.dylib', use_errno=True)
    libproc.proc_listallpids.argtypes = (ctypes.c_void_p, ctypes.c_int)
    libproc.proc_pidpath.argtypes = (ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32)
    count = libproc.proc_listallpids(None, 0)
    if count <= 0:
        raise OSError('无法确认 SUYE 进程已退出。')
    pids = (ctypes.c_int * (count * 2 + 32))()
    used = libproc.proc_listallpids(pids, ctypes.sizeof(pids))
    if used <= 0 or used >= len(pids):
        raise OSError('无法确认 SUYE 进程已退出。')
    executable = ctypes.create_string_buffer(4096)
    prefix = os.fsencode(app) + b'/Contents/'
    return [pid for pid in pids[:used] if pid > 0 and libproc.proc_pidpath(pid, executable, len(executable)) > 0
            and executable.value.startswith(prefix)]


def stop_app(app, launch):
    try:
        result = subprocess.run(['/usr/bin/osascript', '-l', 'JavaScript', '-e', QUIT_SOURCE,
                                 str(app), 'launch' if launch else 'install', BUNDLE_ID, str(QUIT_WAIT_SECONDS)],
                                check=True, timeout=QUIT_WAIT_SECONDS + 5, stdout=subprocess.PIPE, text=True)
    except subprocess.SubprocessError as error:
        raise ValueError('macOS 退出检查未完成。请用 ⌘Q 正常退出 Suye 后重试。') from error
    if message := result.stdout.strip():
        raise ValueError(message)
    deadline = time.monotonic() + 10
    while bundled_processes(app):
        if time.monotonic() >= deadline:
            raise ValueError('SUYE 的浏览器或子进程仍在运行，请正常退出后重试。')
        time.sleep(0.2)


def atomic_install(staged, target, replacing):
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    flag = RENAME_SWAP if replacing else RENAME_EXCL
    if rename(os.fsencode(staged), os.fsencode(target), flag) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(target))


def reinstall(target, optimized, launch):
    target.parent.mkdir(parents=True, exist_ok=True)
    lock = os.open(target.parent, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        replacing = installed_bundle(target)
        original = target.stat() if replacing else None
        work = Path(tempfile.mkdtemp(prefix='.suye-reinstall-', dir=target.parent))
        candidate = work / 'SUYE.app'
        keep_previous = False
        try:
            env = dict(os.environ, SUYE_APP_PATH=str(candidate))
            build = [sys.executable, str(ROOT / 'scripts/build.py'), '--local-install']
            if replacing:
                build.extend(['--sign-like', str(target)])
            if not optimized:
                build.append('--development')
            print('正在构建新版 SUYE…', flush=True)
            subprocess.run(build, cwd=ROOT, env=env, check=True)
            if installed_bundle(target) != replacing:
                raise ValueError('构建期间安装路径已变化，请重新运行。')
            verify_candidate(candidate, target if replacing else None)
            print('正在等待旧版和浏览器子进程正常退出…', flush=True)
            stop_app(target, launch)
            if installed_bundle(target) != replacing or (original and not os.path.samestat(original, target.stat())):
                raise ValueError('重装期间安装路径已变化，请重新运行。')
            atomic_install(candidate, target, replacing)
            if launch:
                try:
                    subprocess.run(['/usr/bin/open', str(target)], check=True)
                except (OSError, subprocess.CalledProcessError):
                    if replacing:
                        try:
                            stop_app(target, launch=False)
                            atomic_install(candidate, target, replacing=True)
                        except (OSError, ValueError, subprocess.SubprocessError) as error:
                            keep_previous = True
                            raise ValueError(f'启动失败，旧版保留在 {candidate}：{error}') from error
                        raise ValueError('新版启动请求失败，已恢复旧版。') from None
                    raise ValueError(f'安装已完成，启动请求失败：{target}') from None
            print(f'SUYE 已安装：{target}', flush=True)
        finally:
            if not keep_previous:
                shutil.rmtree(work, ignore_errors=True)
    finally:
        os.close(lock)


def main():
    parser = argparse.ArgumentParser(description='重建并重装 SUYE，保留标签、书签、登录状态和设置。')
    parser.add_argument('--app', type=Path, help='指定安装目标 .app 路径')
    parser.add_argument('--preview', action='store_true', help='仅显示目标和构建方式')
    parser.add_argument('--optimized', action='store_true', help='使用优化构建，适合性能或正式配置复测')
    parser.add_argument('--no-open', action='store_true', help='仅安装，安装后暂不启动')
    args = parser.parse_args()
    if sys.platform != 'darwin' or platform.machine() != 'arm64':
        parser.exit(1, '重装需要 Apple Silicon Mac 和原生 arm64 Python。\n')
    try:
        target = install_path(args.app, Path.home())
        replacing = installed_bundle(target)
        if args.preview:
            print(f'目标：{target}\n操作：{"替换旧版" if replacing else "首次安装"}，保留浏览资料')
            print(f'构建：{"优化" if args.optimized else "快速开发"}；安装后{"暂不启动" if args.no_open else "启动 SUYE"}')
        else:
            reinstall(target, args.optimized, not args.no_open)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f'重装未完成：{error}\n')


if __name__ == '__main__':
    main()
