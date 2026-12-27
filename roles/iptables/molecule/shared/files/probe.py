"""probe.py <tcp|udp> <src> <sport> <dst> <dport>: print "open" or "dropped".

Anything else, such as a refused connection or no route, is an error: it would
pass for a firewall drop.
"""
import socket
import sys

proto, src, sport, dst, dport = sys.argv[1:]
family = socket.AF_INET6 if ":" in dst else socket.AF_INET
s = socket.socket(family, socket.SOCK_STREAM if proto == "tcp" else socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.settimeout(3)
s.bind((src, int(sport)))
try:
    s.connect((dst, int(dport)))
    if proto == "udp":
        s.send(b"?")
    print("open" if s.recv(2) == b"ok" else "bad answer")
except TimeoutError:
    print("dropped")
