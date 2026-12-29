#!/usr/bin/env python3
"""Use one existing Linux accessory session for typing and opt-in Android mirroring."""
import os
from pathlib import Path
import queue
import shutil
import struct
import subprocess
import threading
import time

import receiver

GUARD = Path(__file__).resolve().parents[1] / 'build' / 'mirror' / 'mirror-guard'
ERRORS = {
    20: '需要安装 adb 和 scrcpy。',
    21: '请在手机上开启 USB 调试并允许这台电脑。',
    22: '没有匹配的调试设备。请检查 USB 调试授权。',
    23: '请将极简触控板留在手机前台后再试。',
    24: '镜像窗口未能正常运行，请检查 scrcpy 版本。',
    25: '镜像已断开。',
}


def decode(frame):
    if len(frame) != 9 or frame[0] != 8:
        return None
    x, y = struct.unpack_from('<II', frame, 1)
    if x & 0xff800000 != 0xc5000000 or y & 0xff800000 != 0x45000000:
        return None
    return '%012x' % (((x & 0x7fffff) << 23) | (y & 0x7fffff))


def observe(chunks, events, paused):
    pending = b''
    for data in chunks:
        if data is None:
            pending = b''
            events.put(('lost', None))
            yield None
            continue
        pending += data
        while len(pending) >= 9:
            frame, pending = pending[:9], pending[9:]
            key = decode(frame)
            if key:
                events.put(('beat', (key, time.monotonic())))
            yield None if paused.is_set() else frame


def consume(port, events, paused):
    class NoInput:
        def insert(self, text):
            return True
    try:
        try:
            desktop = receiver.Desktop()
        except (ImportError, ValueError):
            desktop = NoInput()  # Wayland desktop without AT-SPI can still mirror.
        receiver.receive(observe(receiver.mobile(port), events, paused), desktop)
    except PermissionError:
        events.put(('error', '当前用户没有这个 USB 接口的访问权限。'))
    except (OSError, ValueError, EOFError):
        events.put(('error', '设备已断开或接口正在使用。'))
    finally:
        events.put(('end', None))


def tools():
    local = Path.home() / '.local' / 'share' / 'minimal-trackpad' / 'scrcpy-5.2'
    def find(name):
        path = local / name
        if path.is_file() and os.access(path, os.X_OK):
            return str(path)
        return shutil.which(name, path=os.pathsep.join(
            p for p in os.get_exec_path() if os.path.isabs(p)))
    return find('adb'), find('scrcpy')


class Control:
    """Only a button event may launch a new guard. Never reuse a previous ticket."""
    def __init__(self):
        self.key = self.process = None
        self.deadline = 0
        self.paused = threading.Event()
        self.message = ''

    def beat(self, key, stamp):
        if key != self.key:
            self.reset()
            self.key = key
        self.deadline = stamp + 1.9

    def reset(self):
        self.key = None
        p, self.process = self.process, None
        if p:
            try:
                p.stdin.close()
            except OSError:
                pass
            # Let the guard reap its own process group, even when the panel closes.
            threading.Thread(target=p.wait, daemon=True).start()
        self.paused.clear()

    def tick(self):
        if not self.key:
            return
        if time.monotonic() >= self.deadline:
            self.reset()
            return
        if self.process:
            code = self.process.poll()
            if code is not None:
                self.message = ERRORS.get(code, '镜像已结束。')
                self.reset()
                return
            try:
                self.process.stdin.write(b'.')
            except OSError:
                self.message = ERRORS.get(self.process.poll(), '镜像已断开。')
                self.reset()

    def toggle(self):
        if self.process:
            self.reset()
            self.message = '镜像已停止。'
            return
        self.tick()
        if not self.key:
            return
        adb, scrcpy = tools()
        if not (adb and scrcpy):
            self.message = ERRORS[20]
            return
        self.message = ''
        self.paused.set()
        try:
            self.process = subprocess.Popen([str(GUARD), adb, scrcpy], bufsize=0,
                                            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL,
                                            stderr=subprocess.DEVNULL)
            self.process.stdin.write((self.key + '\n').encode('ascii'))
        except OSError:
            self.reset()
            self.message = '请先运行 bash Mirror/build-linux.sh。'


def main():
    import tkinter as tk
    from tkinter import ttk
    root = tk.Tk()
    root.title('极简触控板')
    panel = ttk.Frame(root, padding=24)
    panel.pack(fill='both', expand=True)
    ttk.Label(panel, text='Android', font=('', 17, 'bold')).pack(anchor='w')
    port = ttk.Combobox(panel, state='readonly', width=38)
    port.pack(fill='x', pady=(12, 0))
    info = ttk.Label(panel, text='选择手机所在的 USB 端口。', wraplength=360)
    info.pack(fill='x', pady=12)
    actions = ttk.Frame(panel)
    actions.pack(fill='x')
    events = queue.Queue()
    control = Control()
    ports = []
    connected = False

    def scan():
        ports.clear()
        labels = []
        try:
            for key, device in sorted(receiver.ports().items()):
                try:
                    name = receiver.attr(device, 'product')
                except OSError:
                    name = 'USB'
                labels.append(key + '  ·  ' + name)
                ports.append(key)
        except OSError:
            info.config(text='USB 设备已变化，请刷新。')
        port.set('')
        port['values'] = labels
        if len(ports) == 1:
            port.current(0)
        connect.config(state='normal' if ports else 'disabled')

    def start():
        nonlocal connected
        if port.current() < 0 or connected:
            return
        connected = True
        control.message = ''
        selected = ports[port.current()]
        port.config(state='disabled')
        connect.config(state='disabled')
        refresh.config(state='disabled')
        threading.Thread(target=consume, args=(selected, events, control.paused),
                         daemon=True).start()

    def update():
        nonlocal connected
        while True:
            try:
                event, data = events.get_nowait()
            except queue.Empty:
                break
            if event == 'beat':
                control.beat(*data)
            elif event == 'error':
                control.message = data
            else:
                control.reset()
                if event == 'end':
                    connected = False
                    port.config(state='readonly')
                    refresh.config(state='normal')
                    scan()
        control.tick()
        toggle.config(state='normal' if control.key else 'disabled',
                      text='停止镜像' if control.process else '开启镜像')
        if control.message:
            info.config(text=control.message)
        elif control.process:
            info.config(text='可用键鼠控制手机。划掉手机端应用即可停止。')
        elif control.key:
            info.config(text='已连接。镜像需要授权这台电脑进行调试。')
        elif connected:
            info.config(text='请解锁手机并打开支持镜像的极简触控板。')
        root.after(250, update)

    refresh = ttk.Button(actions, text='刷新', command=scan)
    refresh.pack(side='left')
    connect = ttk.Button(actions, text='连接', command=start)
    connect.pack(side='left', padx=8)
    toggle = ttk.Button(actions, command=control.toggle)
    toggle.pack(side='right')
    scan()
    update()
    try:
        root.mainloop()
    finally:
        control.reset()


if __name__ == '__main__':
    main()
