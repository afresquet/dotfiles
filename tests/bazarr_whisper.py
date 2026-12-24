"""Run the patched selection methods without importing Bazarr's database or providers."""

import ast
import logging
import operator
import os
import time
from datetime import timedelta
from pathlib import Path
from types import SimpleNamespace as Obj
from unittest.mock import Mock


def method(path, cls, name):
    tree = ast.parse(Path(path).read_text())
    owner = next(c for c in tree.body if isinstance(c, ast.ClassDef) and c.name == cls)
    fn = next(f for f in owner.body if isinstance(f, ast.FunctionDef) and f.name == name)
    namespace = {}
    exec(compile(ast.Module(body=[fn], type_ignores=[]), path, "exec"), globals(), namespace)
    return namespace[name]


logger = logging.getLogger()
Episode = type("Episode", (), {})
MAX_SCORES = {"movie": 120}
language_mapping = {}
wlm = Obj(get_name=str, alpha3_to_alpha2=lambda code: code[:2])


def WhisperAISubtitle(language, video):
    return Obj(language=language, video=video)


def compute_score(matches, *args):
    return max(matches), 0


query = method("providers/whisperai.py", "WhisperAIProvider", "query")
select = method("core.py", "SZProviderPool", "download_best_subtitles")
english = type("Language", (), {"alpha3": "eng", "basename": "en"})()
provider = Obj(languages=[english], ambiguous_language_codes=[])
video = Obj(audio_languages=["spa"], original_path="fixture", name="fixture")
assert query(provider, english, video) is None
video.audio_languages.append("eng")
result = query(provider, english, video)
assert result.task == "transcribe" and result.force_audio_stream == "eng"

download = method("providers/whisperai.py", "WhisperAIProvider", "download_subtitle")
client = Mock(endpoint="http://localhost", pass_video_name=False)
response = client.session.post.return_value
response.content = b""
download(client, result)
params = client.session.post.call_args.kwargs["params"]
assert params["vad_filter"] == "true" and params["video_file"] is None
assert result.content == b""
response.raise_for_status.assert_called_once()


def candidate(name, score):
    return Obj(provider_name=name, language=english, matches={score},
               release_info=name, hearing_impaired_verifiable=False)


whisper = candidate("whisperai", 90)
regular = candidate("regular", 80)
pool = Obj(providers=["regular", "whisperai"], download_subtitle=lambda sub: True)


def search(items, fallback=True):
    return select(pool, items, video, [english], min_score=70, only_one=True,
                  fallback_allowed=fallback)


assert search([whisper, regular]) == [regular]
assert search([whisper], False) == []
assert search([whisper, candidate("regular", 50)]) == [whisper]
pool.providers.remove("whisperai")
assert search([whisper]) == []
