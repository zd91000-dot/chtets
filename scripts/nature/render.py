"""Рисует пейзажи: python render.py <папка> <ширина> <высота> [сцена ...]
Chrome считает кадры на видеокарте и отдаёт их этому же скрипту. Готовые кадры не перерисовываются (FORCE=1 – заново)."""
import http.server, os, re, subprocess, sys, threading, time, tempfile
here = os.path.dirname(os.path.abspath(__file__))
out, w, h = os.path.abspath(sys.argv[1]), sys.argv[2], sys.argv[3]
os.makedirs(out, exist_ok=True)
names = sys.argv[4:] or re.findall(r"^ '([a-z]+-\d)'", open(here + "/scenes.js", encoding="utf8").read(), re.M)
if not os.environ.get("FORCE"): names = [n for n in names if not os.path.exists(f"{out}/{n}.png")]
plan = "&plan=1" if os.environ.get("PLAN") else ""  # PLAN=1: карта глубины, воды и неба вместо картины
left, seen = set(names), [time.time()]
class H(http.server.SimpleHTTPRequestHandler):
    def __init__(s, *a): super().__init__(*a, directory=here)
    def log_message(s, *a): pass
    def do_POST(s):
        b = s.rfile.read(int(s.headers["Content-Length"])); n = s.path.strip("/")
        if n == "log": print(b.decode()[:1500], flush=True)
        elif n in left:
            open(f"{out}/{n}.png", "wb").write(b); left.discard(n); print(n, round(time.time() - seen[0], 1), "с", flush=True)
        seen[0] = time.time(); s.send_response(200); s.end_headers()
if names:
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
    chrome = os.environ.get("CHROME", r"C:\Program Files\Google\Chrome\Application\chrome.exe")
    p = subprocess.Popen([chrome, "--headless=new", "--enable-logging=stderr", "--use-angle=gl", "--disable-gpu-watchdog", "--user-data-dir=" + tempfile.mkdtemp(prefix="tembr-nature-"),
        "--remote-debugging-port=0", f"http://127.0.0.1:{srv.server_port}/render.html?w={w}&h={h}{plan}&n=" + ",".join(names)], stdout=subprocess.DEVNULL, stderr=open(out + "/chrome.log", "w"))
    try:
     while left and time.time() - seen[0] < 600 and p.poll() is None: time.sleep(.3)
    finally: p.terminate()
print("не готово:", *sorted(left)) if left else print("готово")
