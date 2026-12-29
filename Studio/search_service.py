"""Run the loopback search engine for as long as Spice holds its control pipe."""
import os
import select
import signal
import subprocess
import sys
from pathlib import Path

command = [
    str(Path(sys.executable).with_name("granian")),
    "--interface", "wsgi", "--host", "127.0.0.1", "--port", sys.argv[1],
    "--no-ws", "--blocking-threads", "8", "--backpressure", "16",
    "--workers-kill-timeout", "1s", "searx.webapp:app",
]
with subprocess.Popen(command, stdin=subprocess.DEVNULL, start_new_session=True) as server:
    try:
        while server.poll() is None:
            ready, _, _ = select.select([sys.stdin], [], [], 0.25)
            if ready and not os.read(sys.stdin.fileno(), 1):
                break
        else:
            sys.exit(server.returncode)
    finally:
        if server.poll() is None:
            try:
                os.killpg(server.pid, signal.SIGTERM)
                server.wait(timeout=2)
            except subprocess.TimeoutExpired:
                os.killpg(server.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
