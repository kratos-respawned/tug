# Gives each file of the unpacked trees in <tree> the owner, group and mode its manifest lists, through the xattr
# libkrun's virtio-fs reports them from, and the file capabilities cp could not carry. Runs on the Mac.
import ctypes
import os
import stat
import sys

libc = ctypes.CDLL(None, use_errno=True)
no_follow = 0x0001


def set_xattr(path, name, value):
    if libc.setxattr(os.fsencode(path), name, value, len(value), 0, no_follow) != 0:
        raise OSError(ctypes.get_errno(), f"setxattr {name.decode()}", path)


tree = sys.argv[1]
for part in ("system", "vendor"):
    owners = capabilities = 0
    for line in open(os.path.join(tree, f"{part}.manifest")):
        uid, gid, mode, caps, relative = line.rstrip("\n").split(" ", 4)
        path = os.path.normpath(os.path.join(tree, part, relative))
        if stat.S_ISLNK(os.lstat(path).st_mode):
            continue
        set_xattr(path, b"user.containers.override_stat", f"{uid}:{gid}:0{mode}".encode())
        owners += 1
        if caps != "-":
            set_xattr(path, b"security.capability", bytes.fromhex(caps))
            capabilities += 1
    print(f"{part}: {owners} owners and modes, {capabilities} with file capabilities")
