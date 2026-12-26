"""python3 tools/test_ari_shell.py: what python3 does in the app's terminal, without the app. pip needs the internet: --pip"""
import base64, json, os, sys, tempfile, threading, time

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "App", "ShellHelp"))
import ari_shell

work = tempfile.mkdtemp()
site = os.path.join(work, "site")


def run(*words, given="", tty=False, during=None):
    (r_in, w_in), (r_out, w_out) = os.pipe(), os.pipe()
    os.write(w_in, given.encode())
    if not during:
        os.close(w_in)
    got = []
    reader = threading.Thread(target=lambda: [got.append(x) for x in iter(lambda: os.read(r_out, 4096), b"")])
    reader.start()
    if during:
        threading.Timer(0.3, during, [w_in]).start()
    ari_shell.main(base64.b64encode(json.dumps({"words": words, "in": r_in, "out": w_out, "err": w_out, "cwd": work, "site": site, "tty": tty}).encode()))
    os.close(w_out)
    os.close(r_in)
    reader.join()
    return b"".join(got).decode(), ari_shell.status


def write(name, text):
    with open(os.path.join(work, name), "w") as f:
        f.write(text)


out, path, main = sys.stdout, list(sys.path), sys.modules["__main__"]
assert run("python3", "-c", "import sys; print(1 + 1, sys.argv)", "a") == ("2 ['-c', 'a']\n", 0)
assert run("python3", "-V")[0].startswith("Python 3.")
assert run("python3", given="print(input('name? '))\n", tty=False)[1] == 1   # the script was the input, so there's nothing left to ask
assert run("python3", "-c", "print(input('name? '))", given="Bé\n") == ("name? Bé\n", 0)
write("helper.py", "value = 1\n")
write("say.py", "import helper, sys\nprint(__name__, helper.value, __file__, sys.argv[1:])\nsys.exit(3)\n")
assert run("python3", "say.py", "x") == ("__main__ 1 say.py ['x']\n", 3)
write("helper.py", "value = 2000\n")
assert "2000" in run("python3", "say.py")[0], "a changed file is read again"
write("bad.py", "def f():\n    return 1 / 0\nf()\n")
text, status = run("python3", "bad.py")
assert status == 1 and "ZeroDivisionError" in text and "bad.py" in text and "ari_shell" not in text, text
assert run("python3", "nowhere.py")[1] == 1
assert run("python3", "-c", "raise SystemExit('no')") == ("no\n", 1)
assert run("python3", "--what")[1] == 2
text, status = run("python3", given="x = 20\nx + 1\nexit()\n", tty=True)
assert "21" in text and status == 0, text
assert run("python3", "-m", "json.tool", given='{"a":1}') == ('{\n    "a": 1\n}\n', 0)
started = time.time()
assert run("python3", "-c", "while True: pass", during=lambda w: (ari_shell.stop(), os.close(w)))[1] == 130 and time.time() - started < 5
assert run("python3", "-c", "import os; os.environ['X'] = '1'; os.chdir('/')")[1] == 0
assert "X" not in os.environ and sys.stdout is out and sys.path == path and sys.modules["__main__"] is main
if "--pip" in sys.argv:
    text, status = run("pip", "install", "humanize")
    assert status == 0, text
    text = run("python3", "-c", "import humanize; print(humanize.intcomma(12345))")
    assert text == ("12,345\n", 0), text
    text, status = run("pip", "install", "numpy")
    assert status != 0 and "No matching distribution" in text, text
    assert run("python3", "-c", "import urllib.request as u; print(u.urlopen('https://pypi.org/simple/humanize/').status)") == ("200\n", 0)
print("ok")
