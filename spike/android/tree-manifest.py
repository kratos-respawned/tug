# Lists every entry of an unpacked Android partition with what a copy on the Mac loses: owner, group, mode and
# file capabilities. One line each: <uid> <gid> <octal mode> <capabilities as hex or -> <relative path>
import os
import sys

top = sys.argv[1]
for folder, folders, files in os.walk(top):
    for name in [""] + folders + files:
        path = os.path.join(folder, name) if name else folder
        if not name and folder != top:
            continue
        info = os.lstat(path)
        try:
            caps = os.getxattr(path, "security.capability", follow_symlinks=False).hex()
        except OSError:
            caps = "-"
        print(info.st_uid, info.st_gid, oct(info.st_mode & 0o7777)[2:], caps, os.path.relpath(path, top))
