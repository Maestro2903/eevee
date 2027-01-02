from dataclasses import dataclass, field
from typing import Any

from anthropic import AsyncAnthropic

from .agent import Agent
from .approvals import Approvals
from .cloud import Cloud
from .expect import Expect
from .hands import Hands
from .hub import Hub
from .instagram import Instagram
from .knowledge import Knowledge
from .mail import Mail
from .pocket import Pocket
from .pointing import Lessons
from .shown import Found
from .spending import Spending
from .spotify import Spotify
from .whatsapp import WhatsApp
from .work import Work


@dataclass
class Kit:
    hub: Hub
    claude: AsyncAnthropic
    model: str
    strong: str
    knowledge: Knowledge
    agent: Agent
    spotify: Spotify
    mail: Mail
    approvals: Approvals
    lessons: Lessons
    hands: Hands
    whatsapp: WhatsApp
    instagram: Instagram
    work: Work
    expect: Expect
    spending: Spending
    cloud: Cloud
    pocket: Pocket
    routines: Any = None
    watches: Any = None
    texts: Any = None
    coders: Any = None
    plugs: Any = None
    browser: Any = None
    skills: Any = None
    explicit: bool = False
    aloud: bool = False
    opened: str = ""
    finder: str = ""
    eyes: str = ""
    said: str = ""
    asked: Any = lambda: ""
    outside: bool = False
    letter: str = ""
    tainted: bool = False
    words: list[dict] = field(default_factory=list)
    found: Found = field(default_factory=Found)
    computers: dict[str, str] = field(default_factory=dict)
    talk: Any = lambda: None

    def going(self) -> list[str]:
        return [*(f"the background job “{title}”" for title in [*self.agent.titles(), *(self.coders.titles() if self.coders else [])]), *(f"a card for the user to approve ({what})" for what in self.approvals.kinds())]
