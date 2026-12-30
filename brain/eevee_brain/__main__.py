import asyncio
import json
import os
import socket
import sys
from pathlib import Path

import uvicorn
from loguru import logger

from .config import Config
from .moving import bring_everything


async def main() -> None:
    logger.remove()
    logger.add(sys.stderr, level=os.environ.get("EEVEE_LOG", "INFO"), diagnose=False)
    if os.environ.get("EEVEE_DEMO") != "1":
        bring_everything(Path.home())
    config = Config.from_json(sys.stdin.readline())

    from .server import create_app

    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    server = uvicorn.Server(
        uvicorn.Config(create_app(config), log_level="warning", lifespan="on", ws_ping_interval=None)
    )

    async def stop_with_app() -> None:
        await asyncio.to_thread(sys.stdin.read)
        server.should_exit = True
        await asyncio.sleep(3)
        os._exit(0)

    watcher = asyncio.create_task(stop_with_app())
    print(json.dumps({"port": listener.getsockname()[1]}), flush=True)
    await server.serve(sockets=[listener])
    watcher.cancel()


if __name__ == "__main__":
    asyncio.run(main())
