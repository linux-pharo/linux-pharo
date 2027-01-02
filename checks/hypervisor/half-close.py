#!/usr/bin/env python3
"""A client of the Docker server that closes its side before the answer
comes, as the docker command does when it has nothing more to send. Pharo's
sockets cannot, so the tests of the server run this.

    half-close.py PORT COUNT INPUT CREATE

COUNT times: create a container from CREATE (the JSON of the request), attach
to it, send INPUT, close the sending side, start the container, read until the
server closes, and remove the container. Printed: each different output and
how often it came.
"""
import collections
import http.client
import json
import socket
import sys
import time

port, count, data, create = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3].encode(), sys.argv[4]


def ask(method, path, body=None):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=20)
    connection.request(method, path, body, {"Content-Type": "application/json"})
    answer = connection.getresponse().read()
    connection.close()
    return answer


outputs = collections.Counter()
for _ in range(count):
    name = json.loads(ask("POST", "/containers/create", create))["Id"]
    client = socket.create_connection(("127.0.0.1", port), timeout=20)
    client.sendall(
        b"POST /containers/%s/attach?stream=1&stdin=1&stdout=1&stderr=1 HTTP/1.1\r\nHost: x\r\n"
        b"Connection: Upgrade\r\nUpgrade: tcp\r\nContent-Length: 0\r\n\r\n" % name.encode()
    )
    stream = client.makefile("rb")
    while stream.readline().strip():
        pass
    client.sendall(data)
    time.sleep(0.005)
    client.shutdown(socket.SHUT_WR)
    ask("POST", f"/containers/{name}/start")
    try:
        outputs[stream.read()] += 1
    except OSError as error:
        outputs[str(error)] += 1
    client.close()
    ask("DELETE", f"/containers/{name}?force=1")
for output, times in outputs.most_common():
    print(times, output)
