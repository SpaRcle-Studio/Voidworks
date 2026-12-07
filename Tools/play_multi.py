#!/usr/bin/env python3
#
# Starts a host and several clients of Voidworks for network testing and tiles their windows on the screen.
# The game executes "+command arguments" launch arguments as console commands (DevConsole.as), so the host
# runs "+host" and the clients run "+connect" with optional "+net_lag", "+net_loss" and "+net_zones".
#
# Examples:
#   python Tools/play_multi.py                                   host + 1 client, main scene
#   python Tools/play_multi.py --clients 2 --scene Voidworks/Scenes/Test.scene --lag 100 --loss 5 --zones
#   python Tools/play_multi.py --clients 3 --headless-clients    clients without windows (they only stand)
#

import argparse
import glob
import math
import os
import shlex
import subprocess
import sys
import time

PROJECT_DIRECTORY = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
PROJECT_FILE = os.path.join(PROJECT_DIRECTORY, ".srproject")
DEFAULT_ENGINE_DIRECTORY = os.path.abspath(os.path.join(PROJECT_DIRECTORY, "..", "..", "SREngine"))

BUILD_DIRECTORIES = {
    "debug": "cmake-build-debug-visual-studio",
    "release": "cmake-build-release-visual-studio",
}

WINDOW_WAIT_TIMEOUT = 120.0
WINDOW_SETTLE_TIME = 3.0
WINDOW_FIT_TOLERANCE = 2


def FindExecutable(engineDirectory, build):
    executables = glob.glob(os.path.join(engineDirectory, BUILD_DIRECTORIES[build], "Bin", "SREngine_*.exe"))
    if not executables:
        return None
    return max(executables, key=os.path.getmtime)


def Launch(executable, arguments):
    command = [executable, PROJECT_FILE] + arguments
    print("play_multi.py : " + " ".join(command))
    return subprocess.Popen(command, cwd=os.path.dirname(executable))


def GetClientCommands(arguments):
    commands = ["+connect", arguments.address, str(arguments.port)]
    if arguments.lag > 0 or arguments.jitter > 0:
        commands += ["+net_lag", str(arguments.lag), str(arguments.jitter)]
    if arguments.loss > 0:
        commands += ["+net_loss", str(arguments.loss)]
    if arguments.zones:
        commands += ["+net_zones"]
    return commands


def FindProcessWindow(processId):
    import ctypes
    from ctypes import wintypes

    user32 = ctypes.windll.user32
    found = []

    @ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    def Callback(hwnd, _):
        windowProcessId = wintypes.DWORD()
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(windowProcessId))
        if windowProcessId.value == processId and user32.IsWindowVisible(hwnd) and not user32.GetWindow(hwnd, 4):
            found.append(hwnd)
            return False
        return True

    user32.EnumWindows(Callback, 0)
    return found[0] if found else None


def GetGridCells(count):
    """Grid in the work area of the primary monitor: (x, y, width, height) for each window, host first.
    The engine is not DPI aware and this script must not be either: a DPI aware SetWindowPos on its window may be
    ignored with several monitors of different scale. All coordinates here are the engine's scaled ones"""
    import ctypes
    from ctypes import wintypes

    workArea = wintypes.RECT()
    SPI_GETWORKAREA = 0x0030
    ctypes.windll.user32.SystemParametersInfoW(SPI_GETWORKAREA, 0, ctypes.byref(workArea), 0)

    columns = math.ceil(math.sqrt(count))
    rows = math.ceil(count / columns)
    width = (workArea.right - workArea.left) // columns
    height = (workArea.bottom - workArea.top) // rows

    cells = []
    for index in range(count):
        cells.append((workArea.left + (index % columns) * width, workArea.top + (index // columns) * height, width, height))
    return cells


def IsResponsive(hwnd):
    """The engine handles window messages on the thread that also loads scenes: a busy window is replaced by
    a system ghost and does not apply its new position"""
    import ctypes

    result = ctypes.c_size_t()
    SMTO_ABORTIFHUNG = 0x0002
    return ctypes.windll.user32.SendMessageTimeoutW(hwnd, 0, 0, 0, SMTO_ABORTIFHUNG, 1000, ctypes.byref(result)) != 0


def GetRects(hwnd):
    """Window rectangle and its visible frame: the window rectangle includes invisible resize borders"""
    import ctypes
    from ctypes import wintypes

    outer = wintypes.RECT()
    ctypes.windll.user32.GetWindowRect(hwnd, ctypes.byref(outer))

    outerRect = (outer.left, outer.top, outer.right, outer.bottom)

    frame = wintypes.RECT()
    DWMWA_EXTENDED_FRAME_BOUNDS = 9
    if ctypes.windll.dwmapi.DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, ctypes.byref(frame), ctypes.sizeof(frame)) != 0:
        return outerRect, outerRect

    # DWM returns physical pixels regardless of DPI awareness
    topLeft = wintypes.POINT(frame.left, frame.top)
    bottomRight = wintypes.POINT(frame.right, frame.bottom)
    user32 = ctypes.windll.user32
    if not user32.PhysicalToLogicalPointForPerMonitorDPI(hwnd, ctypes.byref(topLeft)) or not user32.PhysicalToLogicalPointForPerMonitorDPI(hwnd, ctypes.byref(bottomRight)):
        return outerRect, outerRect

    return outerRect, (topLeft.x, topLeft.y, bottomRight.x, bottomRight.y)


def IsInCell(visible, cell):
    x, y, width, height = cell
    target = (x, y, x + width, y + height)
    return all(abs(a - b) <= WINDOW_FIT_TOLERANCE for a, b in zip(visible, target))


def FitWindow(hwnd, cell, outer, visible):
    import ctypes

    x, y, width, height = cell
    left = visible[0] - outer[0]
    top = visible[1] - outer[1]
    right = outer[2] - visible[2]
    bottom = outer[3] - visible[3]

    SWP_NOZORDER = 0x0004
    SWP_NOACTIVATE = 0x0010
    ctypes.windll.user32.SetWindowPos(hwnd, None, x - left, y - top, width + left + right, height + top + bottom, SWP_NOZORDER | SWP_NOACTIVATE)


def FitWindows(windowed):
    """The engine places its window by --window-rect itself and does not move it afterwards; here its visible frame
    is fitted to the cell exactly. A window is done when it stays in its cell for WINDOW_SETTLE_TIME"""
    pending = {process.pid: (process, cell) for process, cell in windowed}
    settledSince = {}
    start = time.time()

    while pending and time.time() - start < WINDOW_WAIT_TIMEOUT:
        time.sleep(0.5)

        for pid, (process, cell) in list(pending.items()):
            if process.poll() is not None:
                del pending[pid]
                continue

            hwnd = FindProcessWindow(pid)
            if not hwnd or not IsResponsive(hwnd):
                settledSince.pop(pid, None)
                continue

            outer, visible = GetRects(hwnd)
            if not IsInCell(visible, cell):
                settledSince.pop(pid, None)
                FitWindow(hwnd, cell, outer, visible)
                continue

            now = time.time()
            if now - settledSince.setdefault(pid, now) >= WINDOW_SETTLE_TIME:
                del pending[pid]

    if pending:
        print(f"play_multi.py : {len(pending)} window(s) were not fitted in {WINDOW_WAIT_TIMEOUT:.0f} s, left as the engine placed them")


def Main():
    parser = argparse.ArgumentParser(description="Start a Voidworks host and clients for network testing.")
    parser.add_argument("--clients", type=int, default=1, help="number of clients (default 1)")
    parser.add_argument("--scene", default="", help="scene instead of the main one, relative to Resources: Voidworks/Scenes/Test.scene")
    parser.add_argument("--port", type=int, default=27015)
    parser.add_argument("--address", default="127.0.0.1", help="server address for the clients")
    parser.add_argument("--no-host", action="store_true", help="only clients, the server is already running")
    parser.add_argument("--headless-clients", action="store_true", help="clients without rendering and windows")
    parser.add_argument("--lag", type=int, default=0, help="added ping of each client, ms")
    parser.add_argument("--jitter", type=int, default=0, help="delay variation of each client in each direction, ms")
    parser.add_argument("--loss", type=float, default=0.0, help="lost object states of each client in each direction, percent")
    parser.add_argument("--zones", action="store_true", help="show zone cells and the interest area everywhere")
    parser.add_argument("--host-delay", type=float, default=5.0, help="seconds between the host and the clients, the host must be listening")
    parser.add_argument("--build", choices=sorted(BUILD_DIRECTORIES.keys()), default="debug")
    parser.add_argument("--engine", default=DEFAULT_ENGINE_DIRECTORY, help="SREngine directory with the build")
    parser.add_argument("--exe", default="", help="engine executable instead of the newest one in the build")
    parser.add_argument("--no-tile", action="store_true", help="do not arrange windows")
    parser.add_argument("--commands", default="", help="launch commands for every process after its own: \"+wait 40 +objects 30\"")
    arguments = parser.parse_args()

    executable = arguments.exe or FindExecutable(arguments.engine, arguments.build)
    if not executable or not os.path.isfile(executable):
        print(f"play_multi.py : no engine executable in {arguments.engine} ({arguments.build}), build the engine or pass --exe")
        return 1

    common = ["--run-scene", arguments.scene] if arguments.scene else []

    extraCommands = shlex.split(arguments.commands)

    launches = []
    if not arguments.no_host:
        hostCommands = ["+host", str(arguments.port)] + (["+net_zones"] if arguments.zones else [])
        launches.append((common + hostCommands + extraCommands, True))

    clientArguments = common + (["--headless"] if arguments.headless_clients else []) + GetClientCommands(arguments) + extraCommands
    for _ in range(arguments.clients):
        launches.append((clientArguments, not arguments.headless_clients))

    windowedCount = sum(1 for _, isWindowed in launches if isWindowed)
    isTiled = not arguments.no_tile and sys.platform == "win32" and windowedCount > 1
    cells = GetGridCells(windowedCount) if isTiled else []

    processes = []
    windowed = []
    for index, (launchArguments, isWindowed) in enumerate(launches):
        if index == 1 and not arguments.no_host:
            time.sleep(arguments.host_delay)

        cell = cells[len(windowed)] if isTiled and isWindowed else None
        if cell:
            launchArguments = ["--window-rect", ",".join(str(value) for value in cell)] + launchArguments

        process = Launch(executable, launchArguments)
        processes.append(process)
        if cell:
            windowed.append((process, cell))

    if windowed:
        FitWindows(windowed)

    print(f"play_multi.py : started {len(processes)} processes, close their windows to stop")
    return 0


if __name__ == "__main__":
    sys.exit(Main())
