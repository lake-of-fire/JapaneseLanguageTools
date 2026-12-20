# JapaneseLanguageTools

Japanese text classification, pronunciation and audio helpers used by Manabi Reader.

## Pronunciation recordings

Reader calls `TofuguAudioIndex.configure` with an asynchronous loader for a
checksum-verified UTF-8 TSV. The loader runs off the main actor. Cached MP3s
remain available while the index loads. Missing recordings fall back to speech
synthesis. A later lookup retries a failed load after one minute.

The authoring CSV stays outside the package targets. To prepare a new immutable
asset, run this from the package root in a checkout with Python 3 and Brotli.

```sh
python3 - <<'PY'
import csv, hashlib, pathlib, subprocess
with open("tofugu-audio-index.csv", encoding="utf-8", newline="") as source:
    rows = csv.reader(source)
    assert next(rows) == ["Term", "Values"]
    data = "".join(f"{term}\t{values}\n" for term, values in sorted(rows)).encode()
name = f"tofugu-audio-index-{hashlib.sha256(data).hexdigest()}.tsv.br"
with pathlib.Path(name).open("xb") as target:
    subprocess.run(["brotli", "-q", "11", "-c"], input=data, stdout=target, check=True)
print(name, hashlib.sha1(data).hexdigest())
PY
```

Publish the file under `https://manabi.io/media/audio/tofugu/` and verify the
expanded bytes before updating the filename and expanded checksum in Reader's
`PronunciationIndexDownload`. Keep old URLs available for previous releases.
