# Usage: net_spaced.py <port> [count] [gap ms]   One new connection per request to nginx on a published port,
# spaced out so that each one finds a link ready. Prints the median, 90th and 99th percentile and the worst, in ms.
import socket, sys, time
port, count, gap = int(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 500, float(sys.argv[3]) / 1000 if len(sys.argv) > 3 else 0.015
took = []
for _ in range(count):
    start = time.perf_counter()
    s = socket.create_connection(("127.0.0.1", port)); s.sendall(b"GET / HTTP/1.0\r\n\r\n")
    while s.recv(65536): pass
    s.close(); took.append((time.perf_counter() - start) * 1000); time.sleep(gap)
took.sort()
print("median %.3f  p90 %.3f  p99 %.3f  worst %.3f ms" % (took[count // 2], took[count * 9 // 10], took[count * 99 // 100], took[-1]))
