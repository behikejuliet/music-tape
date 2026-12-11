"""Compile/run standalone Swift suites on the macOS CI host, retaining evidence."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

SUITES = {
    "lyrics": ["LyricsParser.swift", "LyricsParserTests.swift"],
    "eq-presets": ["EQSettings.swift", "EQSettingsTests.swift"],
    "meters": ["AudioLevelMeter.swift", "AudioLevelMeterTests.swift"],
    "queue": ["QueueOperations.swift", "QueueOperationsTests.swift"],
    "snapshot": ["Models.swift", "QueueSnapshot.swift", "QueueSnapshotTests.swift"],
    "transition": ["TransitionSettings.swift", "TransitionTests.swift"],
    "audio-deck-render": ["AudioDeck.swift", "AudioDeckRenderingTests.swift"],
}


def main():
    Path("dist").mkdir(exist_ok=True)
    with Path("dist/tests.log").open("w", encoding="utf-8") as log:
        with tempfile.TemporaryDirectory(prefix="musictape-tests-") as temporary:
            for name, sources in SUITES.items():
                files = [str(Path("Tests" if s.endswith("Tests.swift") else "App/Sources") / s) for s in sources]
                binary = str(Path(temporary) / name)
                for command in (["swiftc", *files, "-o", binary], [binary]):
                    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
                    text = f"$ {' '.join(command)}\n{result.stdout}\nexit={result.returncode}\n"
                    print(text, flush=True)
                    log.write(text)
                    log.flush()
                    if result.returncode:
                        if os.environ.get("GITHUB_ACTIONS"):
                            for line in result.stdout.splitlines()[:40]:
                                print("::error::" + line.replace("%", "%25").replace("\r", "%0D"))
                        return 1
            print(f"PASS: {len(SUITES)} Swift suites (macOS; not iPhone runtime)", file=log)
            print(f"PASS: {len(SUITES)} Swift suites (macOS; not iPhone runtime)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
