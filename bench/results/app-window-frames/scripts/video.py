# mpv playing generated 60 fps video at 1200x800 points (2400x1600 pixels) with film grain, so every frame changes.
import gate, json, sys, time
session = gate.start("mpv", "--no-config", "--no-audio", "--vo=wlshm", "--hwdec=no", "--geometry=2400x1600", "--no-border",
                     "--loop=inf", "--length=60",
                     "av://lavfi:testsrc2=s=2400x1600:r=60,noise=alls=30:allf=t")
host = gate.Host(session)
time.sleep(8)
print(json.dumps({"windows": [(w["width"], w["height"]) for w in host.windows()], **gate.measure(host, 20)}))
gate.stop(session)
