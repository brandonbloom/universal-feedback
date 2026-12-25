import subprocess, re, time, os, sys
out="/tmp/shots"; os.makedirs(out, exist_ok=True); P="org.ufb.littlelist.tv"
def adb(*a): 
    r=subprocess.run(["adb",*a],capture_output=True,text=True,timeout=90); return r.stdout+r.stderr
def sh(*a): return adb("shell",*a)
def shot(n,wait=1.5):
    time.sleep(wait); open(f"{out}/{n}.png","wb").write(subprocess.run(["adb","exec-out","screencap","-p"],capture_output=True).stdout); print("SHOT",n,flush=True)
def key(*k):
    for x in k: sh("input","keyevent",x); time.sleep(.5)
def ui(tag):
    sh("uiautomator","dump","/sdcard/u.xml"); x=sh("cat","/sdcard/u.xml")
    print("UI",tag,[(re.search(r' text="([^"]*)"',n).group(1),"F" if 'focused="true"' in n else "","" if 'enabled="true"' in n else "off") for n in re.findall(r"<node [^>]*>",x) if re.search(r' text="[^"]+"',n) or 'focused="true"' in n],flush=True)
def write(t): sh("input","text",t.replace(" ","%s")); time.sleep(1)
def ime(): print("IME",re.findall(r"mInputShown=\w+",sh("dumpsys","input_method"))[:1], sh("settings","get","secure","default_input_method").strip(),flush=True)
print(adb("install","-r",sys.argv[1])); adb("reverse","tcp:8788","tcp:8788")
sh("settings","put","secure","show_ime_with_hard_keyboard","1")
sh("logcat","-c"); print(sh("am","start","-W","-n",P+"/.MainActivity")); shot("1-app",4); ui("app")
key("DPAD_DOWN","DPAD_CENTER"); key("DPAD_UP","DPAD_UP","DPAD_UP"); ui("on button"); key("DPAD_CENTER"); shot("2-open",4); ime(); ui("open")
write("The list jumps to the top when I check off a task."); shot("3-typed"); ime()
key("BACK"); shot("4-back"); ime(); ui("back")
key("DPAD_RIGHT"); shot("5-picture"); ui("picture"); key("DPAD_CENTER"); shot("6-included"); ui("included")
key("DPAD_DOWN"); shot("7-send"); ui("send"); key("DPAD_CENTER"); shot("8-failed",3); ui("failed")
key("BACK"); shot("9-closed"); ui("closed"); key("DPAD_CENTER"); shot("10-kept",3); ime(); ui("kept")
s=subprocess.Popen(["/tmp/ufb","sink","-tracker","-port","8788","-dir","/tmp/inbox","-name","Little List"]); time.sleep(2)
key("BACK","DPAD_DOWN"); ui("before retry"); key("DPAD_CENTER"); shot("11-sent",1); shot("12-after",5); ui("after")
print(subprocess.run("find /tmp/inbox -type f | head -20; find /tmp/inbox -name '*.md' -exec cat {} +; find /tmp/inbox -name '*.jpg' -exec cp {} /tmp/shots/received.jpg \\;",shell=True,capture_output=True,text=True).stdout,flush=True)
# The remote's record key, long text, and the keyboard's own send action.
key("MEDIA_RECORD"); time.sleep(3); write("When I open the list from another room the TV takes a while and then shows last week instead of this week. " * 3); shot("13-long"); key("ENTER"); shot("14-enter",2); ui("enter")
print(sh("am","start","-W","-n",P+"/.VideoActivity")); time.sleep(3); shot("15-video"); key("MEDIA_RECORD"); shot("16-video-feedback",4); key("BACK"); shot("17-video-panel")
sh("am","force-stop",P); rec=subprocess.Popen(["adb","shell","screenrecord","--time-limit","60","--bit-rate","3000000","/sdcard/v.mp4"]); time.sleep(1)
sh("am","start","-W","-n",P+"/.MainActivity"); time.sleep(2); key("DPAD_DOWN","DPAD_CENTER","DPAD_UP","DPAD_UP"); time.sleep(1); key("DPAD_CENTER"); time.sleep(3)
for w in "The list jumps to the top when I check off a task.".split(): write(w+" ") if w!="task." else write(w)
time.sleep(1); key("BACK"); time.sleep(1); key("DPAD_RIGHT"); time.sleep(1); key("DPAD_CENTER"); time.sleep(1.5); key("DPAD_DOWN"); time.sleep(1); key("DPAD_CENTER"); time.sleep(5)
sh("pkill","-INT","screenrecord"); rec.wait(20); time.sleep(1); adb("pull","/sdcard/v.mp4",out+"/tour.mp4")
print("CRASHES",sh("logcat","-d","-b","crash")[-3000:])
