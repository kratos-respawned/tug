import sys, collections
import xml.etree.ElementTree as ET

# Usage: tp.py export.xml [needle...]: on-CPU samples by thread, leaf function, and inclusive counts of needles.
root = ET.parse(sys.argv[1]).getroot()
ids = {}
def resolve(e):
    if 'ref' in e.attrib:
        return ids[e.attrib['ref']]
    if 'id' in e.attrib:
        ids[e.attrib['id']] = e
    for c in e:
        resolve(c)
    return e

threads = collections.Counter()
leaves = collections.Counter()
inclusive = collections.Counter()
needles = sys.argv[2:]
total = 0
for row in root.iter('row'):
    thread = resolve(row.find('thread'))
    tname = thread.attrib.get('fmt', '?')
    bt = row.find('tagged-backtrace')
    if bt is None: bt = row.find('backtrace')
    if bt is None:
        continue
    bt = resolve(bt)
    frames = [resolve(f).attrib.get('name', '?') for f in bt.findall('frame')]
    total += 1
    threads[tname.split(' ')[0] + ' ' + (tname.split('(')[0][-30:])] += 1
    leaves[frames[0] if frames else '?'] += 1
    seen = set()
    for f in frames:
        for n in needles:
            if n in f and n not in seen:
                inclusive[n] += 1
                seen.add(n)
print('samples', total)
for t, c in threads.most_common(8): print(f'{c:6d}  {t}')
print('-- leaves')
for t, c in leaves.most_common(25): print(f'{c:6d}  {t[:110]}')
print('-- inclusive')
for t, c in inclusive.most_common(): print(f'{c:6d}  {t}')
