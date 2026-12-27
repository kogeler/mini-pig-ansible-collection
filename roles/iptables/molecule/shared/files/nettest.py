"""Traffic for the scenarios. The namespace is entered per thread: one process serves all.

nettest.py serve <netns>,... <first port>-<last port>
    Answer every TCP connection and UDP datagram, IPv4 and IPv6; then echo.
nettest.py probe < {"hosts": {name: {netns, v4, v6}}, "probes": [...]}
    Run the probes at once, fail if one ends other than expected. A probe:
    from, to    names of hosts
    port        with tcp and udp
    want        open; dropped: no answer; rejected: refused; unreachable: no neighbour
    proto       tcp (default), udp, icmp
    family      4 or 6, both by default
    sport, uid, repeat, timeout
nettest.py hold <netns> <src> <dst> <port> <file>
    Connect, write "connected"; when <file>.go exists, use the connection
    again and write "alive" or "dead".
nettest.py hammer <netns> <src> <dst> <port> <times> <command>...
    Connect without a pause while the command runs <times> times.

An empty <netns> is the host. Every target answers on every probed port, so a
refused connection is the firewall's work.
"""
import ctypes
import errno
import json
import os
import pathlib
import selectors
import socket
import subprocess
import sys
import threading
import time

libc = ctypes.CDLL(None, use_errno=True)


def enter(netns):
    if netns:
        with open("/var/run/netns/" + netns) as fh:
            if libc.setns(fh.fileno(), 0x40000000):  # CLONE_NEWNET
                raise OSError(ctypes.get_errno(), "setns " + netns)


def new_socket(address, kind):
    s = socket.socket(socket.AF_INET6 if ":" in address else socket.AF_INET, kind)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    return s


def serve(netns, ports):
    first, last = map(int, ports.split("-"))
    poll = selectors.DefaultSelector()

    def bind():
        # The host first: a thread does not find its way back.
        for name in sorted(netns.split(",")):
            enter(name)
            for port in range(first, last + 1):
                for address in ("0.0.0.0", "::"):
                    for kind in (socket.SOCK_STREAM, socket.SOCK_DGRAM):
                        s = new_socket(address, kind)
                        if address == "::":
                            s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
                        s.bind((address, port))
                        if kind == socket.SOCK_STREAM:
                            s.listen()
                        poll.register(s, selectors.EVENT_READ, kind)

    binder = threading.Thread(target=bind)
    binder.start()
    binder.join()
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as s:
        s.sendto(b"READY=1", os.environ["NOTIFY_SOCKET"])
    while True:
        for key, _ in poll.select():
            s = key.fileobj
            try:
                if key.data == socket.SOCK_DGRAM:
                    s.sendto(b"ok", s.recvfrom(64)[1])
                elif key.data == socket.SOCK_STREAM:
                    conn, _ = s.accept()
                    poll.register(conn, selectors.EVENT_READ, "connection")
                    conn.sendall(b"ok")
                elif data := s.recv(64):
                    s.sendall(data)
                else:
                    raise EOFError
            except (OSError, EOFError):
                if key.data == "connection":
                    poll.unregister(s)
                    s.close()


def run_probe(p, src, dst):
    enter(src["netns"])
    libc.setfsuid(p.get("uid", 0))
    ver, proto, timeout = p["ver"], p.get("proto", "tcp"), p.get("timeout", 3)
    if proto == "icmp":
        ping = subprocess.run(["ping", "-c1", "-W%d" % timeout, "-I", src[ver], dst[ver]], capture_output=True, text=True)
        if "port unreachable" in ping.stdout.lower():
            return "rejected"
        return {0: "open", 1: "dropped"}.get(ping.returncode, ping.stderr)
    s = new_socket(dst[ver], socket.SOCK_STREAM if proto == "tcp" else socket.SOCK_DGRAM)
    s.settimeout(timeout)
    try:
        s.bind((src[ver], p.get("sport", 0)))
        s.connect((dst[ver], p["port"]))
        if proto == "udp":
            s.send(b"?")
        return "open" if s.recv(2) == b"ok" else "bad answer"
    except TimeoutError:
        return "dropped"
    except ConnectionRefusedError:
        return "rejected"
    except OSError as e:
        return "unreachable" if e.errno == errno.EHOSTUNREACH else repr(e)
    finally:
        s.close()


def probe():
    data = json.load(sys.stdin)
    hosts, jobs = data["hosts"], []
    for p in data["probes"]:
        for ver in ("v4", "v6"):
            if str(p.get("family", ver[1])) == ver[1]:
                jobs += [dict(p, ver=ver)] * p.get("repeat", 1)
    got = [None] * len(jobs)

    def run(i, p):
        got[i] = run_probe(p, hosts[p["from"]], hosts[p["to"]])

    # Not a pool: the namespace and the uid of a probe must not reach the next one.
    threads = [threading.Thread(target=run, args=job) for job in enumerate(jobs)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    wrong = 0
    for p, outcome in zip(jobs, got):
        bad = outcome != p["want"]
        wrong += bad
        print("%s %s > %s %s %s %s: %s%s" % ("WRONG" if bad else "ok   ", p["from"], p["to"], p["ver"], p.get("proto", "tcp"),
                                            p.get("port", ""), outcome, ", want " + p["want"] if bad else ""))
    sys.exit(1 if wrong else 0)


def hold(netns, src, dst, port, state):
    enter(netns)
    state, go = pathlib.Path(state), pathlib.Path(state + ".go")
    go.unlink(missing_ok=True)
    s = new_socket(dst, socket.SOCK_STREAM)
    s.settimeout(5)
    s.bind((src, 0))
    s.connect((dst, int(port)))
    state.write_text("connected" if s.recv(2) == b"ok" else "bad answer")
    while not go.exists():
        time.sleep(0.2)
    try:
        s.sendall(b"again")
        state.write_text("alive" if s.recv(5) == b"again" else "dead")
    except OSError:
        state.write_text("dead")


def hammer(netns, src, dst, port, times, *command):
    done, count = threading.Event(), {"attempts": 0, "open": 0}

    def connect():
        enter(netns)
        while not done.is_set():
            s = new_socket(dst, socket.SOCK_STREAM)
            s.settimeout(0.02)
            s.bind((src, 0))
            count["attempts"] += 1
            if s.connect_ex((dst, int(port))) == 0:
                count["open"] += 1
            s.close()

    worker = threading.Thread(target=connect)
    worker.start()
    try:
        for _ in range(int(times)):
            subprocess.run(command, check=True, stdout=subprocess.DEVNULL)
    finally:
        done.set()
        worker.join()
    print(json.dumps(count))


{"serve": serve, "probe": probe, "hold": hold, "hammer": hammer}[sys.argv[1]](*sys.argv[2:])
