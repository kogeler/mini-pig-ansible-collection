"""Answer every TCP connection and UDP datagram on the given ports, IPv4 and IPv6."""
import socket
import sys
import threading


def tcp(sock):
    while True:
        conn, _ = sock.accept()
        conn.sendall(b"ok")
        conn.close()


def udp(sock):
    while True:
        _, peer = sock.recvfrom(64)
        sock.sendto(b"ok", peer)


for family in (socket.AF_INET, socket.AF_INET6):
    for port in map(int, sys.argv[1:]):
        for kind, serve in ((socket.SOCK_STREAM, tcp), (socket.SOCK_DGRAM, udp)):
            s = socket.socket(family, kind)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if family == socket.AF_INET6:
                s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
            s.bind(("", port))
            if kind == socket.SOCK_STREAM:
                s.listen()
            threading.Thread(target=serve, args=(s,)).start()
