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


def TileWindows(processes):
    """Grid in the work area of the primary monitor, in launch order: host first"""
    import ctypes
    from ctypes import wintypes

    user32 = ctypes.windll.user32
    windows = {}
    start = time.time()

    while len(windows) < len(processes) and time.time() - start < WINDOW_WAIT_TIMEOUT:
        for process in processes:
            if process.pid not in windows and process.poll() is None:
                hwnd = FindProcessWindow(process.pid)
                if hwnd:
                    windows[process.pid] = hwnd
        time.sleep(0.5)

    if len(windows) < len(processes):
        print(f"play_multi.py : found {len(windows)} of {len(processes)} windows, tiling them only")

    if not windows:
        return

    workArea = wintypes.RECT()
    SPI_GETWORKAREA = 0x0030
    user32.SystemParametersInfoW(SPI_GETWORKAREA, 0, ctypes.byref(workArea), 0)

    count = len(windows)
    columns = math.ceil(math.sqrt(count))
    rows = math.ceil(count / columns)
    width = (workArea.right - workArea.left) // columns
    height = (workArea.bottom - workArea.top) // rows

    index = 0
    for process in processes:
        hwnd = windows.get(process.pid)
        if not hwnd:
            continue
        column = index % columns
        row = index // columns
        user32.MoveWindow(hwnd, workArea.left + column * width, workArea.top + row * height, width, height, True)
        index += 1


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
    arguments = parser.parse_args()

    executable = arguments.exe or FindExecutable(arguments.engine, arguments.build)
    if not executable or not os.path.isfile(executable):
        print(f"play_multi.py : no engine executable in {arguments.engine} ({arguments.build}), build the engine or pass --exe")
        return 1

    common = ["--run-scene", arguments.scene] if arguments.scene else []
    processes = []

    if not arguments.no_host:
        hostCommands = ["+host", str(arguments.port)] + (["+net_zones"] if arguments.zones else [])
        processes.append(Launch(executable, common + hostCommands))

        if arguments.clients > 0:
            time.sleep(arguments.host_delay)

    clientArguments = common + (["--headless"] if arguments.headless_clients else []) + GetClientCommands(arguments)
    clients = []
    for _ in range(arguments.clients):
        clients.append(Launch(executable, clientArguments))

    processes += clients

    windowed = processes if not arguments.headless_clients else [p for p in processes if p not in clients]
    if not arguments.no_tile and sys.platform == "win32" and len(windowed) > 1:
        TileWindows(windowed)

    print(f"play_multi.py : started {len(processes)} processes, close their windows to stop")
    return 0


if __name__ == "__main__":
    sys.exit(Main())
