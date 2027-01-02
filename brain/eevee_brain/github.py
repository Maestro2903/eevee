import asyncio
import base64
import json
import re
import shutil

import httpx

from .computer import output
from .here import DEVICE, WINDOWS

API = "https://api.github.com/"
_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}")
_REPO = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}")


class GitHubError(Exception):
    ...


async def get(path: str, **params: str | int):
    gh = shutil.which("gh", path=None if WINDOWS else "/opt/homebrew/bin:/usr/local/bin:/usr/bin")
    if gh:
        query = str(httpx.QueryParams(params))
        text = await output(gh, "api", "--method", "GET", f"{path}?{query}" if query else path)
        try:
            found = json.loads(text)
            if not (isinstance(found, dict) and "message" in found and "status" in found):
                return found
        except ValueError:
            pass
    if path == "user" or path.startswith("user/"):
        raise GitHubError(f"GitHub isn't signed in on this {DEVICE}. Give a username, or run gh auth login in {'PowerShell' if WINDOWS else 'Terminal'}.")
    try:
        async with httpx.AsyncClient(base_url=API, timeout=15, follow_redirects=True) as http:
            reply = await http.get(path, params=params)
    except httpx.HTTPError:
        raise GitHubError("GitHub couldn't be reached.") from None
    if reply.status_code == 404:
        raise GitHubError("GitHub has nothing by that name, or it's private.")
    if reply.status_code != 200:
        raise GitHubError("GitHub refused the request. It may be asking for a pause.")
    return reply.json()


def _row(repo: dict) -> dict:
    return {"title": repo["full_name"], "url": repo["html_url"], "site": repo.get("language") or "", "about": repo.get("description") or "",
            "stars": repo.get("stargazers_count", 0), "updated": (repo.get("pushed_at") or "")[:10], "private": repo.get("private", False)}


async def look(kind: str, name: str) -> dict:
    name = name.strip().removeprefix("https://github.com/").strip("@/ ")
    if kind == "search":
        found = await get("search/repositories", q=name[:200], per_page=8)
        return {"title": name, "text": f"{found['total_count']:,} repositories match.", "sources": [_row(r) for r in found["items"]]}
    if kind == "repository":
        if "/" not in name:
            if not re.fullmatch(r"[A-Za-z0-9._-]{1,100}", name):
                raise GitHubError("Which repository? Give its name.")
            name = f"{(await get('user'))['login']}/{name}"
        if not _REPO.fullmatch(name):
            raise GitHubError("That isn't a repository name.")
        repo = await get(f"repos/{name}")
        try:
            readme = base64.b64decode((await get(f"repos/{name}/readme"))["content"]).decode(errors="replace")[:6000]
        except (GitHubError, KeyError, TypeError):
            readme = ""
        issues = repo.get("open_issues_count", 0)
        return {"title": repo["full_name"], "sources": [_row(repo)], "readme": readme,
                "text": f"{repo['stargazers_count']:,} stars, {issues:,} open issues and pull requests."}
    if name and not _NAME.fullmatch(name):
        raise GitHubError("That isn't a GitHub username.")
    who, repos = await asyncio.gather(
        get(f"users/{name}" if name else "user"),
        get(f"users/{name}/repos" if name else "user/repos", sort="pushed", per_page=8),
    )
    count = who["public_repos"]
    return {"title": who.get("name") or who["login"], "sources": [_row(r) for r in repos],
            "text": f"{who.get('bio') or who['login']} {count:,} public repositories, {who['followers']:,} followers."}
