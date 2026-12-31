import httpx
from loguru import logger


async def allow(url: str, access: str, phones: list[dict[str, str]]) -> bool:
    try:
        async with httpx.AsyncClient(timeout=20) as http:
            reply = await http.put(f"{url}/keys/phones", json={"phones": phones}, headers={"Authorization": f"Bearer {access}"})
    except httpx.HTTPError as e:
        logger.warning(f"the iPhones allowed to open the keys couldn't be told to the relay: {type(e).__name__}")
        return False
    return reply.status_code == 200
