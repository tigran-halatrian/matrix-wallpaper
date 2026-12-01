#!/usr/bin/env python3
"""Build and verify a universal, self-installing macOS download (no client build tools)."""
import hashlib
from pathlib import Path
import plistlib
import stat
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parent


def run(*args):
    subprocess.run([str(x) for x in args], check=True)


def main():
    run('python3', ROOT / 'build_install.py', '--build-only', '--sanitize', '--universal')
    version = plistlib.loads((ROOT / 'Info.plist').read_bytes())['CFBundleShortVersionString']
    name = f'MatrixWallpaper-{version}'
    output = ROOT / 'dist'
    output.mkdir(exist_ok=True)
    archive = output / f'{name}-macOS-universal.zip'
    app = ROOT / 'build/MatrixWallpaper.app'
    instructions = f'''Matrix Wallpaper {version} — macOS 12+ — Apple silicon + Intel

INSTALL
1. Unzip the download and open MatrixWallpaper.app in the extracted folder.
2. Click Install. The app, screen saver and login agent are installed for your user.
3. Use the 01 menu for settings. Select Matrix in macOS Screen Saver settings.

No Python, Xcode, Terminal commands or administrator access are needed.
This build is ad-hoc signed, not notarized. macOS may require approval in
System Settings > Privacy & Security > Open Anyway after an initial launch attempt.
That approval may also be needed for Matrix.saver. The application preserves
macOS security settings; it does not remove quarantine attributes.
Apple's instructions: https://support.apple.com/102445

Installed locations:
  ~/Applications/MatrixWallpaper.app
  ~/Library/Screen Savers/Matrix.saver
  ~/Library/LaunchAgents/local.matrixwallpaper.plist

Existing preferences are retained; replaced installations are backed up under
~/Library/Application Support/MatrixWallpaper/Backups/.
To remove: choose another screen saver, quit Matrix using the 01 menu, then move
the installed app, Matrix.saver and local.matrixwallpaper.plist to the Trash.

УСТАНОВКА
1. Распакуйте архив и откройте MatrixWallpaper.app из распакованной папки.
2. Нажмите «Установить». Права администратора и инструменты разработчика не нужны.
3. Настройки доступны в меню 01. Выберите Matrix в настройках заставки macOS.

Сборка подписана ad-hoc, без нотарификации. После первой попытки запуска macOS
может потребовать разрешение: Системные настройки > Конфиденциальность и
безопасность > Всё равно открыть. Такое же разрешение может понадобиться заставке.
Приложение сохраняет текущие параметры и резервную копию заменённых файлов.
Для удаления выберите другую заставку, завершите Matrix через меню 01 и переместите
установленные приложение, Matrix.saver и local.matrixwallpaper.plist в Корзину.

Source and MIT license: https://github.com/tigran-halatrian/matrix-wallpaper
'''
    with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as package:
        for path in sorted(app.rglob('*')):
            if path.is_symlink():
                raise RuntimeError(f'Unexpected symlink in release: {path.name}')
            if not path.is_file():
                continue
            relative = f'{name}/MatrixWallpaper.app/{path.relative_to(app).as_posix()}'
            entry = zipfile.ZipInfo(relative, date_time=(2026, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.compress_type = zipfile.ZIP_DEFLATED
            executable = bool(path.stat().st_mode & stat.S_IXUSR)
            entry.external_attr = (stat.S_IFREG | (0o755 if executable else 0o644)) << 16
            package.writestr(entry, path.read_bytes())
        package.writestr(f'{name}/INSTALL.txt', instructions)
        package.writestr(f'{name}/LICENSE', (ROOT / 'LICENSE').read_bytes())
    # Check what Archive Utility users actually receive, including executable modes.
    with tempfile.TemporaryDirectory(prefix='matrix-release-verify-') as temporary:
        destination = Path(temporary)
        run('/usr/bin/ditto', '-x', '-k', archive, destination)
        unpacked = destination / name / 'MatrixWallpaper.app'
        run('codesign', '--verify', '--strict', '--deep', unpacked)
        for executable in [unpacked / 'Contents/MacOS/MatrixWallpaper',
                           unpacked / 'Contents/Resources/Matrix.saver/Contents/MacOS/Matrix']:
            arches = subprocess.check_output(['lipo', '-archs', str(executable)], text=True).split()
            assert set(arches) == {'arm64', 'x86_64'}, arches
            assert executable.stat().st_mode & stat.S_IXUSR
            strings = subprocess.check_output(['strings', str(executable)])
            assert b'/Users/' not in strings, 'A builder home path leaked into a binary'
    checksum = hashlib.sha256(archive.read_bytes()).hexdigest()
    (output / 'SHA256SUMS').write_text(f'{checksum}  {archive.name}\n')
    print(f'Release download: {archive}\nSHA-256: {checksum}')


if __name__ == '__main__':
    main()
