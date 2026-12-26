"""python3 and pip in the app's terminal. App/Terminal/Python.swift calls main() for each command. There's one Python for the whole app, so every run gets its own streams and __main__, and cleans up after itself."""
import base64, builtins, code, ctypes, glob, importlib, json, os, runpy, sys, threading, traceback, types

status = 0
_running = None
_kept = None   # what a run starts from

USAGE = "python3 [-c code | -m module | file.py | -] [words]\nWithout anything it's interactive. exit() leaves it.\n"


def _pip():
    return next(iter(glob.glob(os.path.join(os.path.dirname(os.__file__), "ensurepip", "_bundled", "pip-*.whl"))), None)


def _pip_install(words, site):
    """Only packages written wholly in Python: iOS doesn't let an app load code it didn't come with."""
    if words[:1] == ["install"]:
        words = ["install", "--target", site, "--upgrade", "--only-binary=:all:", "--platform", "any", *words[1:]]
    elif words[:1] == ["uninstall"]:
        words = ["uninstall", "--yes", *words[1:]]
    sys.path.insert(0, _pip())
    sys.argv = ["pip", *words]
    os.environ.update(PIP_DISABLE_PIP_VERSION_CHECK="1", PIP_USE_DEPRECATED="legacy-certs", PIP_NO_INPUT="1", PIP_PROGRESS_BAR="off", PIP_NO_CACHE_DIR="1", PIP_ROOT_USER_ACTION="ignore")
    keep, sys.addaudithook = sys.addaudithook, lambda hook: None   # pip blocks imports after installing, for as long as Python runs. Here that's until the app closes
    try:
        runpy.run_module("pip", run_name="__main__", alter_sys=True)
    finally:
        sys.addaudithook = keep


def _run(words, tty, space):
    if words[:1] in (["-V"], ["--version"]):
        print("Python", sys.version.split()[0])
    elif words[:1] in (["-h"], ["--help"]):
        print(USAGE, end="")
    elif words[:1] == ["-c"] and len(words) > 1:
        sys.argv = ["-c", *words[2:]]
        sys.path.insert(0, "")
        exec(compile(words[1], "<string>", "exec"), space)
    elif words[:1] == ["-m"] and len(words) > 1:
        sys.argv = words[1:]
        sys.path.insert(0, os.getcwd())
        runpy.run_module(words[1], run_name="__main__", alter_sys=True)
    elif words and words[0] != "-":
        if words[0].startswith("-"):
            print(USAGE, end="", file=sys.stderr)
            raise SystemExit(2)
        sys.argv = words
        sys.path.insert(0, os.path.dirname(os.path.abspath(words[0])))
        with open(words[0], "rb") as f:
            text = f.read()
        space["__file__"] = words[0]
        exec(compile(text, words[0], "exec"), space)
    elif tty and not words:
        sys.argv = [""]
        sys.path.insert(0, "")
        code.interact(banner=f"Python {sys.version.split()[0]}. exit() leaves it.", local=space, exitmsg="")
    else:
        sys.argv = words or [""]
        sys.path.insert(0, "")
        exec(compile(sys.stdin.read(), "<stdin>", "exec"), space)


def main(job):
    global status, _running, _kept
    job = json.loads(base64.b64decode(job))
    status, _running = 0, threading.get_ident()
    home = os.path.dirname(os.__file__)
    before = _kept = _kept or (list(sys.path), dict(os.environ), list(sys.meta_path))
    here, streams, modules = os.getcwd(), (sys.stdin, sys.stdout, sys.stderr, sys.argv, sys.modules.get("__main__"), sys.excepthook), set(sys.modules)
    given = [open(os.dup(job[name]), how, encoding="utf-8", errors="replace", buffering=1) for name, how in (("in", "r"), ("out", "w"), ("err", "w"))]
    main_module = types.ModuleType("__main__")
    main_module.__builtins__ = builtins
    try:
        os.chdir(job["cwd"])
        sys.stdin, sys.stdout, sys.stderr = given
        sys.modules["__main__"] = main_module
        os.makedirs(job["site"], exist_ok=True)
        importlib.invalidate_caches()   # what pip added since the last run
        sys.path.append(job["site"])
        if job["words"][0].startswith("pip"):
            _pip_install(job["words"][1:], job["site"])
        else:
            _run(job["words"][1:], job["tty"], main_module.__dict__)
    except SystemExit as e:
        status = e.code if isinstance(e.code, int) else 0 if e.code is None else 1
        if status and not isinstance(e.code, int):
            print(e.code, file=given[2])
    except KeyboardInterrupt:
        status = 130
        print("\nKeyboardInterrupt", file=given[2])
    except BrokenPipeError:
        status = 141
    except BaseException as e:
        status = 1
        own = e.__traceback__
        while own and own.tb_frame.f_code.co_filename == __file__:   # only their part
            own = own.tb_next
        traceback.print_exception(type(e), e, own, file=given[2])
    finally:
        _running = None
        for stream in given:
            try:
                stream.close()
            except OSError:
                pass
        sys.stdin, sys.stdout, sys.stderr, sys.argv, sys.modules["__main__"], sys.excepthook = streams
        sys.path[:], sys.meta_path[:] = before[0], before[2]
        os.environ.clear()
        os.environ.update(before[1])
        os.chdir(here)
        for name in set(sys.modules) - modules:   # their own files may have changed by the next run
            file = getattr(sys.modules[name], "__file__", None) or ""
            if not file.startswith(home) or "ensurepip" in file:
                del sys.modules[name]


def stop():
    """Ctrl-C, from another thread. A long sleep or a slow download only notices when it's over."""
    if _running:
        ctypes.pythonapi.PyThreadState_SetAsyncExc(ctypes.c_ulong(_running), ctypes.py_object(KeyboardInterrupt))
