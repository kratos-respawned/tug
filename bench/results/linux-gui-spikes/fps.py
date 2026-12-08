import sys
ts=[float(l) for l in open(sys.argv[1]) if l.strip()]
t0=float(sys.argv[2]) if len(sys.argv)>2 else None
if not ts: print("no frames"); sys.exit()
# bursts: frames separated by < 0.2 s
bursts=[[ts[0]]]
for t in ts[1:]:
    (bursts[-1].append(t) if t-bursts[-1][-1]<0.2 else bursts.append([t]))
span=ts[-1]-ts[0]
print(f"frames {len(ts)} over {span:.2f}s = {len(ts)/span if span else 0:.1f} fps overall")
for b in bursts:
    if len(b)>3:
        d=b[-1]-b[0]; ints=sorted(b[i+1]-b[i] for i in range(len(b)-1))
        print(f"  burst {len(b)} frames in {d:.2f}s = {(len(b)-1)/d:.1f} fps, median interval {ints[len(ints)//2]*1000:.1f} ms, p90 {ints[int(len(ints)*0.9)]*1000:.1f} ms")
