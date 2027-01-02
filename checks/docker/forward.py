#!/usr/bin/env python3
"""Forward a Unix socket to a TCP port of this computer, both ways and with
the end of each: forward.py SOCKET PORT. Ends with the process that started it
closing its standard input."""
import asyncio
import sys


async def pump(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
        writer.write_eof()
    except (ConnectionError, OSError):
        pass


async def serve(path, port):
    async def connected(reader, writer):
        there, here = await asyncio.open_connection("127.0.0.1", port)
        await asyncio.gather(pump(reader, here), pump(there, writer))
        here.close()
        writer.close()

    await asyncio.start_unix_server(connected, path)
    await asyncio.get_running_loop().run_in_executor(None, sys.stdin.read)


asyncio.run(serve(sys.argv[1], int(sys.argv[2])))
