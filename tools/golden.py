"""Writes tests/golden.json: token ids and vectors of the reference implementation.

uv run --no-project --index https://download.pytorch.org/whl/cpu \
    --with torch --with transformers --with sentencepiece python tools/golden.py
"""

import json
from pathlib import Path

import torch
from transformers import AutoModel, AutoTokenizer

MODEL = "intfloat/multilingual-e5-small"
REVISION = "614241f622f53c4eeff9890bdc4f31cfecc418b3"
Q, P = "query: ", "passage: "
FIXTURES = [
    (Q, "come si chiama il gatto?"),
    (P, "Il gatto di Mario si chiama Pallina."),
    (Q, "how long are pages cached?"),
    (P, "La cache HTTP davanti al sito scade dopo dieci minuti."),
    (P, "The deploy script restarts the worker after running migrations."),
    (P, "Perché l'università è così lontana? Città, caffè, più, già."),
    (P, "naïve façade — “quotes”, ellipsis… and a dash–range"),
    (P, "fn main() -> u8 { let x: u64 = 0xff; x.to_u8() } // src/main.blood:42"),
    (P, "https://example.com/path?query=1&x=2#frag user@example.com"),
    (P, "日本語のテキストと中文文本，以及한국어。"),
    (P, "Ｆｕｌｌｗｉｄｔｈ　ｔｅｘｔ ① ㎏ ﬁne"),
    (P, "emoji 😃🚀 and ❤️ mixed"),
    (P, "tabs\tand\nnewlines\r\n  and   many    spaces"),
    (P, "ALL CAPS, MiXeD CaSe, snake_case, kebab-case, CamelCaseIdentifier"),
    (Q, "x"),
    (P, "La cache serve le pagine più richieste. " * 150),
]

tokenizer = AutoTokenizer.from_pretrained(MODEL, revision=REVISION)
model = AutoModel.from_pretrained(MODEL, revision=REVISION).eval()

entries = []
for prefix, text in FIXTURES:
    text = text.strip()
    batch = tokenizer(prefix + text, truncation=True, max_length=512, return_tensors="pt")
    with torch.no_grad():
        hidden = model(**batch).last_hidden_state
    mask = batch["attention_mask"].unsqueeze(-1)
    vec = torch.nn.functional.normalize((hidden * mask).sum(1) / mask.sum(1), dim=1)[0]
    entries.append({
        "prefix": prefix,
        "text": text,
        "ids": batch["input_ids"][0].tolist(),
        "vec": [round(x, 7) for x in vec.tolist()],
    })

out = Path(__file__).parent.parent / "tests" / "golden.json"
out.write_text(json.dumps(entries, ensure_ascii=False) + "\n", encoding="utf-8")
print(out, len(entries), [len(e["ids"]) for e in entries])
