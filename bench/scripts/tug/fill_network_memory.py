import re, socket, subprocess, sys, time
# Usage: fill_network_memory.py [CONNECTIONS] [SECONDS]   No Tug involved. Queues 2 MiB that nobody reads on each
# of 40 loopback connections, which takes the Mac's pool of 16 KB network buffers to its limit, holds them
# for 6 s and lets go. Prints the pool and the count of refused requests at each step. Every program on the
# Mac that sends on a network pauses while it runs, other VMs included.
connections = int(sys.argv[1]) if len(sys.argv) > 1 else 40
seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 6

def pool():
    report = subprocess.run(["netstat", "-m"], capture_output=True, text=True).stdout
    return ", ".join(re.search(pattern, report).group(0) for pattern in (r"\d+/\d+ mbuf 16KB clusters in use", r"\d+ requests for memory denied"))

listener = socket.socket(); listener.bind(("127.0.0.1", 0)); listener.listen(512)
print("before  ", pool(), flush=True)
held = []
for _ in range(connections):
    sender = socket.socket(); sender.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4 << 20); sender.connect(listener.getsockname())
    receiver = listener.accept()[0]; receiver.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 << 20)
    sender.setblocking(False)
    try:
        sent = 0
        while sent < 2 << 20: sent += sender.send(b"x" * 65536)
    except BlockingIOError: pass
    held.append((sender, receiver))
print("filled  ", pool(), flush=True)
time.sleep(seconds)
print("held    ", pool(), flush=True)
for sender, receiver in held: sender.close(); receiver.close()
time.sleep(1)
print("released", pool(), flush=True)
