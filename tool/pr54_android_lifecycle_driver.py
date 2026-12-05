"""Bounded Android native acceptance driver; run from the repository root.

Examples:
  python3 tool/pr54_android_lifecycle_driver.py --serial emulator-5564
  python3 tool/pr54_android_lifecycle_driver.py --back-only --serial emulator-5564
  python3 tool/pr54_android_lifecycle_driver.py --picker-only --skip-cancel --serial emulator-5564
"""

import argparse
import hashlib
import re
import struct
import subprocess
import time
import xml.etree.ElementTree as ET
import zlib

package = 'it.benitomatteobercini.moliseis'
remote_image = '/sdcard/Pictures/pr54_acceptance.png'


def adb(*args, timeout=20):
    return subprocess.check_output(
        ['adb', '-s', serial, *args], text=True, timeout=timeout
    )


def png(path):
    def chunk(kind, data):
        crc = zlib.crc32(kind + data) & 0xffffffff
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', crc)

    width = height = 512
    row = b'\x00' + bytes((48, 132, 196, 255)) * width
    image = (
        b'\x89PNG\r\n\x1a\n'
        + chunk(b'IHDR', struct.pack('>2I5B', width, height, 8, 6, 0, 0, 0))
        + chunk(b'IDAT', zlib.compress(row * height))
        + chunk(b'IEND', b'')
    )
    with open(path, 'wb') as output:
        output.write(image)


def activity(expectation, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        output = adb('shell', 'dumpsys', 'activity', 'activities')
        row = next((line for line in output.splitlines() if 'topResumedActivity=' in line), '')
        if expectation == 'picker' and re.search(r'photopicker|documentsui', row, re.I):
            return row
        if expectation == 'app' and package in row:
            return row
        time.sleep(0.25)
    raise RuntimeError(f'No {expectation} foreground activity observed')


def current_focus():
    windows = adb('shell', 'dumpsys', 'window', 'displays')
    return next(
        (line.strip() for line in windows.splitlines() if 'mCurrentFocus=' in line),
        'focus unavailable',
    )


def wait_for_input_focus(expectation, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        focus = current_focus()
        if expectation == 'picker' and re.search(r'photopicker|documentsui', focus, re.I):
            return focus
        if expectation == 'app' and package in focus:
            return focus
        time.sleep(0.25)
    raise RuntimeError(f'No {expectation} input window focus observed: {focus}')


def identity(label):
    row = activity('app')
    pid = adb('shell', 'pidof', package).strip()
    focus = current_focus()
    print(f'{label}: pid={pid}; activity={row.strip()}; {focus}', flush=True)


def send_back(label):
    row = activity('app')
    focus = wait_for_input_focus('app')
    pid = adb('shell', 'pidof', package).strip()
    print(f'Before {label}: pid={pid}; activity={row.strip()}; {focus}', flush=True)
    started = time.monotonic()
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK', timeout=18)
    identity(f'after {label}')
    print(f'ADB delivered app Back for {label} in {time.monotonic() - started:.2f}s', flush=True)


def cancel_picker():
    row = activity('picker')
    focus = wait_for_input_focus('picker')
    pid = adb('shell', 'pidof', package).strip()
    print(
        f'Cancelling native picker: pid={pid}; activity={row.strip()}; {focus}',
        flush=True,
    )
    started = time.monotonic()
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK', timeout=18)
    try:
        identity('after native picker cancellation')
    except RuntimeError:
        row = activity('picker')
        root = picker_hierarchy(timeout=20)
        print(
            'Picker remained foreground after one focused Back; fresh state: '
            f'{row.strip()}',
            flush=True,
        )
        for node in root.iter('node'):
            label = node_label(node)
            if label:
                print(
                    'Picker node: '
                    f'label={label!r}, enabled={node.attrib.get("enabled")}, '
                    f'bounds={node.attrib.get("bounds")}',
                    flush=True,
                )
        raise
    print(f'ADB dismissed the native picker in {time.monotonic() - started:.2f}s', flush=True)


def picker_hierarchy(timeout=45):
    deadline = time.monotonic() + timeout
    path = '/data/local/tmp/pr54_picker.xml'
    while time.monotonic() < deadline:
        try:
            # Remove first so failed dumps cannot accidentally reuse stale XML.
            adb('shell', 'rm', '-f', path, timeout=5)
            adb('shell', 'uiautomator', 'dump', path, timeout=25)
            xml = adb('exec-out', 'cat', path, timeout=5)
            return ET.fromstring(xml)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, ET.ParseError):
            time.sleep(0.5)
    raise RuntimeError('Photo Picker did not expose a fresh accessibility hierarchy')


def node_label(node):
    return node.attrib.get('text') or node.attrib.get('content-desc') or ''


def node_center(node):
    bounds = re.fullmatch(
        r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]',
        node.attrib.get('bounds', ''),
    )
    if bounds is None:
        return None
    left, top, right, bottom = map(int, bounds.groups())
    if right <= left or bottom <= top:
        return None
    return (left + right) // 2, (top + bottom) // 2


def photo_tile(timeout=45):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        root = picker_hierarchy(timeout=max(1, deadline - time.monotonic()))
        for node in root.iter('node'):
            label = node_label(node)
            center = node_center(node)
            if label.startswith('Photo taken on ') and center is not None:
                return label, center[0], center[1]
        time.sleep(0.35)
    raise RuntimeError('Photo Picker did not expose a live accessible photo tile')


def select_image(label):
    row = activity('picker')
    pid = adb('shell', 'pidof', package).strip()
    print(f'Native picker foreground: pid={pid}; activity={row.strip()}', flush=True)
    resolution = adb('shell', 'wm', 'size')
    if '1280x2856' not in resolution:
        raise RuntimeError(f'Unexpected emulator resolution: {resolution.strip()}')
    title, x, y = photo_tile()
    print(f'Live accessible photo tile: {title!r}, center=({x},{y})', flush=True)
    adb(
        'shell', 'input', 'touchscreen', 'swipe',
        str(x), str(y), str(x), str(y), '120',
    )
    print(f'ADB sent one 120 ms native touch to the media item for {label}', flush=True)
    try:
        activity('app', timeout=6)
    except RuntimeError:
        row = activity('picker')
        print(
            f'Picker remained foreground after tile touch: {row.strip()}; '
            'reading a fresh hierarchy before any further input',
            flush=True,
        )
        root = picker_hierarchy(timeout=15)
        for node in root.iter('node'):
            label_text = node_label(node)
            if label_text:
                print(
                    'Picker node: '
                    f'label={label_text!r}, clickable={node.attrib.get("clickable")}, '
                    f'enabled={node.attrib.get("enabled")}, bounds={node.attrib.get("bounds")}',
                    flush=True,
                )
        parents = {
            child: parent
            for parent in root.iter('node')
            for child in parent
        }
        confirmation = next(
            (
                node
                for node in root.iter('node')
                if node.attrib.get('enabled') == 'true'
                and node_label(node).strip().casefold() in {'add', 'select', 'use', 'done'}
                and node_center(node) is not None
            ),
            None,
        )
        if confirmation is None:
            raise RuntimeError(
                'Picker remained foreground and exposed no enabled Add/Select/Use/Done action'
            )
        control = confirmation
        ancestor = parents.get(confirmation)
        while ancestor is not None:
            if ancestor.attrib.get('clickable') == 'true' and node_center(ancestor) is not None:
                control = ancestor
                break
            ancestor = parents.get(ancestor)
        confirm_x, confirm_y = node_center(control)
        print(
            f'Activating observed enabled picker confirmation '
            f'{node_label(confirmation)!r} at ({confirm_x},{confirm_y}); '
            f'clickable ancestor={control.attrib.get("clickable") == "true"}',
            flush=True,
        )
        adb('shell', 'input', 'tap', str(confirm_x), str(confirm_y))
        activity('app', timeout=30)
    print(f'ADB completed native selection for {label}', flush=True)
    identity(f'after {label}')


def install_media():
    local_image = '/private/tmp/pr54_acceptance.png'
    png(local_image)
    adb('shell', 'mkdir', '-p', '/sdcard/Pictures')
    adb('push', local_image, remote_image)
    adb(
        'shell', 'am', 'broadcast',
        '-a', 'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
        '-d', f'file://{remote_image}',
    )
    time.sleep(2)
    with open(local_image, 'rb') as image_file:
        return hashlib.sha1(image_file.read()).hexdigest()


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--serial', required=True, help='ADB emulator serial, such as emulator-5564')
parser.add_argument('--picker-only', action='store_true', help='run native picker scenarios only')
parser.add_argument('--back-only', action='store_true', help='run dirty and busy Back scenarios only')
parser.add_argument('--skip-cancel', action='store_true', help='skip the intermediate native cancellation control')
args = parser.parse_args()
serial = args.serial
if re.fullmatch(r'emulator-[A-Za-z0-9._-]+', serial) is None:
    parser.error('serial must identify an emulator-* device')
picker_only = args.picker_only
back_only = args.back_only
skip_cancel = args.skip_cancel
if back_only and picker_only:
    parser.error('--back-only and --picker-only are mutually exclusive')
image_digest = '' if back_only else install_media()
markers = {}
if not back_only:
    markers.update({
        'ADMIN_ANDROID_PICKER_SELECT_READY': lambda: select_image('initial selection'),
        'ADMIN_ANDROID_PICKER_CANCEL_READY': cancel_picker,
        'ADMIN_ANDROID_PICKER_RETIRE_READY': lambda: select_image('late retired-owner selection'),
        'ADMIN_ANDROID_PICKER_SUCCESSOR_READY': lambda: select_image('successor selection'),
    })
if skip_cancel:
    markers.pop('ADMIN_ANDROID_PICKER_CANCEL_READY', None)
if not picker_only:
    markers.update({
        'ADMIN_ANDROID_DIRTY_BACK_READY': lambda: send_back('dirty Editor'),
        'ADMIN_ANDROID_BUSY_BACK_READY': lambda: send_back('running Save Progress'),
    })

seen = set()
command = [
    'flutter', 'test', '--no-pub', '--no-uninstall',
    'integration_test/admin_workspace_android_lifecycle_test.dart',
    '-d', serial, '--reporter', 'expanded',
]
if image_digest:
    command.append(f'--dart-define=ADMIN_ANDROID_PICKER_SHA1={image_digest}')
if picker_only:
    command.append('--dart-define=ADMIN_ANDROID_PICKER_ONLY=true')
if back_only:
    command.append('--dart-define=ADMIN_ANDROID_BACK_ONLY=true')
if skip_cancel:
    command.append('--dart-define=ADMIN_ANDROID_SKIP_NATIVE_PICKER_CANCEL=true')
run = None
try:
    run = subprocess.Popen(
        command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, bufsize=1,
    )
    for line in run.stdout:
        print(line, end='', flush=True)
        marker = line.strip()
        if marker in markers and marker not in seen:
            seen.add(marker)
            markers[marker]()
    status = run.wait(timeout=45)
    if status:
        raise SystemExit(status)
finally:
    if run is not None and run.poll() is None:
        run.terminate()
    try:
        top = adb('shell', 'dumpsys', 'activity', 'activities')
        focused = next(
            (line.strip() for line in top.splitlines() if 'topResumedActivity=' in line),
            '',
        )
        if re.search(r'photopicker|documentsui', focused, re.I):
            print(
                'Cleanup found native picker still foreground; sending one '
                f'Back after focus check: {focused}',
                flush=True,
            )
            adb('shell', 'input', 'keyevent', 'KEYCODE_BACK', timeout=18)
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        print(f'Could not verify native picker cleanup state: {error}', flush=True)

missing = set(markers) - seen
if missing:
    raise RuntimeError(f'Host driver did not observe markers: {sorted(missing)}')
print('All bounded native Android actions completed', flush=True)
