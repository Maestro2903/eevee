import subprocess
import sys
import time
import types

import numpy as np

from eevee_brain.knowledge import Embedder


def test_the_search_model_leaves_memory_when_nobody_searches(monkeypatch, tmp_path):
    made = []

    class Model:
        def __init__(self, *_, **how):
            made.append(how)

        def query_embed(self, texts):
            return iter([np.ones(3)] * len(texts))
        embed = query_embed

    monkeypatch.setitem(sys.modules, "fastembed", types.SimpleNamespace(TextEmbedding=Model))
    monkeypatch.setattr(Embedder, "rests_after", 0.3)
    e = Embedder(tmp_path)
    for _ in range(4):
        assert e(["a", "b"]).shape == (2, 3)
        time.sleep(0.12)
    assert len(made) == 1 and made[0]["enable_cpu_mem_arena"] is False, "in use it stays"
    end = time.time() + 5
    while e._model is not None and time.time() < end:
        time.sleep(0.02)
    assert e._model is None
    assert e(["a"], query=True).shape == (1, 3) and len(made) == 2


def test_starting_loads_no_library_for_later():
    late = subprocess.run([sys.executable, "-c", "import sys, eevee_brain.server; print([m for m in ('langgraph', 'langchain_core', 'fastembed', 'neonize', 'instagrapi', 'docx', 'pypdf') if m in sys.modules])"],
                          capture_output=True, text=True, timeout=50)
    assert late.stdout.strip() == "[]", late.stdout + late.stderr
