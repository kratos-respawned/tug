"""Sets the guest clock as tugd does on a Mac clock change, but to a simulated Mac time.

Usage: python3 simulated_host_time.py <seconds from now>   (0 restores the true time)
"""
import os
import socket
import struct
import sys
import time

seconds = float(sys.argv[1])
with socket.socket(socket.AF_UNIX) as agent:
    agent.connect(os.path.expanduser("~/.tug/run/agent.sock"))
    agent.sendall(f"time {time.time_ns() + int(seconds * 1e9)}\n".encode())
    length = struct.unpack("!I", agent.recv(4, socket.MSG_WAITALL))[0]
    print("agent:", agent.recv(length, socket.MSG_WAITALL).decode())
