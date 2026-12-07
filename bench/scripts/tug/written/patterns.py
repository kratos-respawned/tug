# Runs in the container. Writes files in /w with random patterns of writes, appends, sparse writes,
# truncates and reads in between, never through the Mac, and prints "name sha256 size" of what the
# container reads back at the end.
import hashlib, os, random, sys

random.seed(int(sys.argv[1]))
for index in range(int(sys.argv[2])):
    name = f"/w/p{index}"
    fd = os.open(name, os.O_RDWR | os.O_CREAT | os.O_TRUNC, 0o644)
    size = 0
    for _ in range(random.randint(1, 8)):
        step = random.choice(["append", "append", "write", "sparse", "truncate", "read", "reopen"])
        if step == "append":
            data = os.urandom(random.choice([1, 100, 950, 4095, 4096, 4097, 9000, 70000]))
            os.pwrite(fd, data, size)
            size += len(data)
        elif step == "write" and size:
            offset = random.randrange(size)
            data = os.urandom(random.choice([1, 300, 4096, 5000]))
            os.pwrite(fd, data, offset)
            size = max(size, offset + len(data))
        elif step == "sparse":
            offset = size + random.choice([1, 4096, 5000, 20000])
            data = os.urandom(random.choice([1, 700, 4096]))
            os.pwrite(fd, data, offset)
            size = offset + len(data)
        elif step == "truncate" and size:
            size = random.randrange(size + 1)
            os.ftruncate(fd, size)
        elif step == "read" and size:
            os.pread(fd, random.randint(1, size), random.randrange(size))
        elif step == "reopen":
            os.close(fd)
            fd = os.open(name, os.O_RDWR)
    os.close(fd)
for index in range(int(sys.argv[2])):
    with open(f"/w/p{index}", "rb") as f:
        data = f.read()
    print(f"p{index}", hashlib.sha256(data).hexdigest(), len(data))
