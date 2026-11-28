"""Check the Windows worktree and numerical DSP without Apple SDK dependencies."""

from __future__ import annotations

import cmath
import math
import plistlib
import re
import shutil
import subprocess
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ALLOWED_IMPORTS = {
    "Accelerate", "AVFoundation", "Charts", "Combine", "CoreGraphics", "Darwin",
    "Foundation", "FoundationXML", "PDFKit", "PhotosUI",
    "SwiftUI", "UIKit", "UniformTypeIdentifiers", "XCTest", "ZIPFoundation",
    "PitchLab",
}


def check_swift(source: str, name: str) -> None:
    """Scan delimiters, nested comments and escaped/raw/multiline interpolated strings."""
    assert source.strip(), f"{name}: empty file"
    opening = {"(": ")", "[": "]", "{": "}"}

    def require(condition: bool, offset: int, message: str) -> None:
        assert condition, f"{name}:{source.count(chr(10), 0, offset) + 1}: {message}"

    def string(start: int, quotes: str, hashes: str) -> int:
        pos = start
        end = quotes + hashes
        escape = "\\" + hashes
        while pos < len(source):
            if source.startswith(end, pos):
                return pos + len(end)
            if source.startswith(escape, pos):
                code = pos + len(escape)
                if source.startswith("(", code):
                    pos = scan(code + 1, ")")
                else:
                    pos = code + 1
            else:
                require(quotes == '"""' or source[pos] != "\n", pos, "newline in string")
                pos += 1
        require(False, start, "unterminated string")
        return pos

    def scan(pos: int, close: str | None = None) -> int:
        start = pos
        while pos < len(source):
            char = source[pos]
            if source.startswith("//", pos):
                newline = source.find("\n", pos)
                pos = len(source) if newline < 0 else newline + 1
            elif source.startswith("/*", pos):
                depth, pos = 1, pos + 2
                while depth and pos < len(source):
                    if source.startswith("/*", pos):
                        depth, pos = depth + 1, pos + 2
                    elif source.startswith("*/", pos):
                        depth, pos = depth - 1, pos + 2
                    else:
                        pos += 1
                require(depth == 0, pos, "unterminated block comment")
            elif char == '"' or char == "#":
                match = re.match(r'(#*)("""|")', source[pos:]) if char == "#" else None
                if match:
                    pos = string(pos + len(match[0]), match[2], match[1])
                elif char == '"':
                    quotes = '"""' if source.startswith('"""', pos) else '"'
                    pos = string(pos + len(quotes), quotes, "")
                else:
                    pos += 1
            elif char in opening:
                pos = scan(pos + 1, opening[char])
            elif char in opening.values():
                require(char == close, pos, f"unexpected {char}, expected {close}")
                return pos + 1
            else:
                pos += 1
        require(close is None, start, f"missing closing {close}")
        return pos

    scan(0)
    imports = re.findall(r"^\s*(?:@testable\s+)?import\s+(\w+)\s*$", source, re.M)
    assert imports, f"{name}: missing imports"
    assert len(imports) == len(set(imports)), f"{name}: duplicate imports"
    assert set(imports) <= ALLOWED_IMPORTS, f"{name}: unexpected imports {set(imports) - ALLOWED_IMPORTS}"
    if name.startswith("PitchLabTests/"):
        assert {"PitchLab", "XCTest"} <= set(imports), f"{name}: test imports"
    elif name.startswith("PitchLabUITests/"):
        assert "XCTest" in imports and "PitchLab" not in imports, f"{name}: UI test imports"
    else:
        assert not {"PitchLab", "XCTest"} & set(imports), f"{name}: test dependency in app"


def read_strings(path: Path) -> dict[str, str]:
    """Read a .strings table and reject malformed or duplicate entries."""
    source = path.read_text(encoding="utf-8-sig")
    trivia = re.compile(r"(?:\s+|//[^\n]*|/\*.*?\*/)*", re.S)
    quoted = r'"((?:\\[^\r\n]|[^"\\\r\n])*)"'
    entry = re.compile(rf"{quoted}{trivia.pattern}={trivia.pattern}{quoted}{trivia.pattern};", re.S)
    entries = {}
    offset = 0
    while (offset := trivia.match(source, offset).end()) < len(source):
        line = source.count("\n", 0, offset) + 1
        match = entry.match(source, offset)
        assert match, f"{path}:{line}: expected a quoted key and value followed by a semicolon"
        key, value = match.groups()
        assert key not in entries, f"{path}:{line}: duplicate key {key!r}"
        assert key and value, f"{path}:{line}: empty key or translation"
        entries[key] = value
        offset = match.end()
    return entries


def verify_localizations() -> None:
    directories = [ROOT / "PitchLab" / f"{locale}.lproj" for locale in ("en", "zh-Hans")]
    en, zh = (read_strings(path / "Localizable.strings") for path in directories)
    assert en.keys() == zh.keys(), (
        f"Missing zh-Hans keys: {sorted(en.keys() - zh.keys())}\n"
        f"Missing en keys: {sorted(zh.keys() - en.keys())}"
    )
    required = {"学院", "测音高", "钢琴", "听音测试", "练唱", "考级",
                "settings.language.section", "settings.language.label", "settings.language.system"}
    assert required <= en.keys(), f"Missing localization keys: {sorted(required - en.keys())}"
    assert en["学院"] == "Academy" and zh["学院"] == "学院"
    assert not any(key.startswith("access.") for key in en), "Obsolete purchase strings"
    format_token = re.compile(r"%(?:%|(?:\d+\$)?[+#0 -]*\d*(?:\.\d+)?(?:ll|l)?[@df])")
    for key in en:
        expected = sorted(format_token.findall(key))
        for locale, entries in (("en", en), ("zh-Hans", zh)):
            assert sorted(format_token.findall(entries[key])) == expected, f"{locale}: format arguments differ for {key!r}"
    literal = r'"((?:\\[^\r\n(]|[^"\\\r\n])*)"'
    key_context = (
        r"\b(?:AppLanguageStore\.localized(?:Format)?|Text|Button|Label|Section|Picker|Toggle|"
        r"NavigationLink|ContentUnavailableView|LabeledContent|AcademyMetric|navigationTitle|"
        r"accessibilityLabel|accessibilityHint|alert)\(\s*(?:label:\s*)?"
        r"|\b(?:titleKey|objectiveKey|promptKey):\s*"
    )
    for path in (ROOT / "PitchLab").rglob("*.swift"):
        source = path.read_text(encoding="utf-8-sig")
        keys = set(re.findall(rf"(?:{key_context}){literal}", source))
        for options in re.findall(r"\boptionKeys:\s*\[([^\]\n]*)\]", source):
            keys.update(re.findall(literal, options))
        missing = {key for key in keys - en.keys() if key.strip()}
        assert not missing, f"{path}: missing localization keys {sorted(missing)}"
        assert not re.search(r"\bString\(localized:|\bNSLocalizedString\(", source), path
    for directory in directories:
        info = read_strings(directory / "InfoPlist.strings")
        assert {"CFBundleDisplayName", "NSMicrophoneUsageDescription"} <= info.keys()
    print(f"PASS valid localization tables and identical English/Simplified Chinese keys ({len(en)} keys)")


def verify_project() -> None:
    verify_localizations()
    files = [path for target in ("PitchLab", "PitchLabTests", "PitchLabUITests")
             for path in sorted((ROOT / target).rglob("*.swift"))]
    assert files, "no Swift sources"
    for path in files:
        check_swift(path.read_text(encoding="utf-8-sig"), path.relative_to(ROOT).as_posix())
    print(f"PASS Swift lexical delimiters, strings and imports ({len(files)} files)")
    if swiftc := shutil.which("swiftc"):
        for target in ("PitchLab", "PitchLabTests", "PitchLabUITests"):
            sources = [str(path.relative_to(ROOT)) for path in files if path.relative_to(ROOT).parts[0] == target]
            subprocess.run([swiftc, "-frontend", "-parse", *sources], cwd=ROOT, check=True)
        print("PASS Swift compiler syntax parse")
    else:
        print("SKIP Swift compiler parse (swiftc unavailable)")

    project = (ROOT / "project.yml").read_text(encoding="utf-8")
    workflow = (ROOT / ".github/workflows/ios.yml").read_text(encoding="utf-8")
    app = (ROOT / "PitchLab/App/PitchLabApp.swift").read_text(encoding="utf-8")
    tabs = (ROOT / "PitchLab/ContentView.swift").read_text(encoding="utf-8")
    assert "@main" in app and "ContentView()" in app
    assert tabs.count(".tabItem") == 5
    destinations = ("AcademyHomeView", "PitchView", "PianoView", "QuizView", "PracticeView")
    for name in destinations:
        assert f"{name}()" in tabs and any(p.name == f"{name}.swift" for p in files), name
    assert r".environment(\.locale, languageStore.locale)" in tabs
    assert ".id(languageStore.effectiveLanguageCode)" in tabs
    quiz = (ROOT / "PitchLab/Features/Quiz/QuizView.swift").read_text(encoding="utf-8")
    home = (ROOT / "PitchLab/Features/Academy/AcademyHomeView.swift").read_text(encoding="utf-8")
    practice = (ROOT / "PitchLab/Features/Practice/PracticeView.swift").read_text(encoding="utf-8")
    assert "GradedExamView()" in quiz and '"academy-quiz-exams"' in quiz
    for name, source in (("AcademyHomeView", home), ("PracticeView", practice), ("QuizView", quiz)):
        assert "SupportSettingsButton()" in source, name
    for name in ("Pitch", "Piano"):
        assert "SupportSettingsButton()" in (ROOT / f"PitchLab/Features/{name}/{name}View.swift").read_text(encoding="utf-8")
    assert "VocalAssessmentView()" in home
    assert "IPHONEOS_DEPLOYMENT_TARGET: 17.0" in project and "SWIFT_VERSION: 5.0" in project
    for target in ("PitchLab", "PitchLabTests", "PitchLabUITests"):
        assert re.search(rf"^  {target}:\n(?:    .+\n)*?    sources: \[{target}\]$", project, re.M), target
    assert "excludes:" not in project
    packages = project.split("packages:\n", 1)[1].split("\ntargets:", 1)[0]
    assert re.findall(r"^  (\w+):", packages, re.M) == ["ZIPFoundation"]
    assert "feat/vocal-mastery-suite" in workflow and "xcodegen generate" in workflow
    assert re.search(r"^  developmentLanguage: zh-Hans$", project, re.M)
    assert re.search(r"^  knownRegions: \[zh-Hans, en\]$", project, re.M)
    assert re.search(r"^        CFBundleDevelopmentRegion: zh-Hans$", project, re.M)
    assert re.search(r"^        CFBundleLocalizations: \[zh-Hans, en\]$", project, re.M)
    assert re.search(r"^        CFBundleAllowMixedLocalizations: true$", project, re.M)

    plist_path = ROOT / "PitchLab/Info.plist"
    usage = re.search(r"^        NSMicrophoneUsageDescription: (.+)$", project, re.M)
    assert usage and "vocal acoustics" in usage[1] and "on your device" in usage[1]
    assert "UILaunchScreen: {}" in project and "path: PitchLab/Info.plist" in project
    assert "CFBundleDocumentTypes:" in project and "UTImportedTypeDeclarations:" in project
    assert all(f"[{ext}]" in project for ext in ("svp", "musicxml", "mxl", "lrc"))
    if plist_path.exists():
        with plist_path.open("rb") as handle:
            plist = plistlib.load(handle)
        assert plist["NSMicrophoneUsageDescription"] == usage[1]
        assert "UILaunchScreen" in plist and plist["CFBundleDocumentTypes"] and plist["UTImportedTypeDeclarations"]
        assert plist["CFBundleDevelopmentRegion"] == "zh-Hans"
        assert {"zh-Hans", "en"} <= set(plist.get("CFBundleLocalizations", []))
        assert plist["CFBundleAllowMixedLocalizations"] is True
    print("PASS five tabs, routes, XcodeGen sources, CI branch and Info.plist inputs")

    for path in (ROOT / "PitchLab").rglob("*.swift"):
        source = path.read_text(encoding="utf-8-sig")
        assert not re.search(r"\bStoreKit\b|\bAppStore\b|--ui-test-unlocked", source), path
        if path.parent.name != "Access":
            assert not re.search(r"\b(?:PracticeAccess(?:Store|Panel)?|PracticeGate|allowsPractice)\b", source), path
    print("PASS app features have no purchase or trial gates")


def db(value: float) -> float:
    return 10 * math.log10(max(1e-12, value))


def peak_offset(a: float, b: float, c: float) -> float:
    curvature = a - 2 * b + c
    return min(0.5, max(-0.5, 0.5 * (a - c) / curvature)) if abs(curvature) > 1e-9 else 0


def powers(samples: list[float], fft_count: int = 4096) -> list[float]:
    """Hann-windowed radix-2 forward FFT using the same unscaled complex convention."""
    spectrum = [
        complex(value * (0.5 - 0.5 * math.cos(2 * math.pi * i / (len(samples) - 1))))
        for i, value in enumerate(samples)
    ] + [0j] * (fft_count - len(samples))
    j = 0
    for i in range(1, fft_count):
        bit = fft_count >> 1
        while j & bit:
            j ^= bit
            bit >>= 1
        j ^= bit
        if i < j:
            spectrum[i], spectrum[j] = spectrum[j], spectrum[i]
    width = 2
    while width <= fft_count:
        step = cmath.exp(-2j * math.pi / width)
        for start in range(0, fft_count, width):
            phase = 1 + 0j
            for i in range(start, start + width // 2):
                a, b = spectrum[i], phase * spectrum[i + width // 2]
                spectrum[i], spectrum[i + width // 2] = a + b, a - b
                phase *= step
        width *= 2
    return [abs(value) ** 2 for value in spectrum[:fft_count // 2]]


def period(samples: list[float], sample_rate: float) -> tuple[float, float] | None:
    count = len(samples)
    mean = sum(samples) / count
    centered = [value - mean for value in samples]
    energy = [0.0]
    for value in centered:
        energy.append(energy[-1] + value * value)
    first, last = max(2, int(sample_rate / 1300)), min(count // 2, int(sample_rate / 65))
    correlation = [0.0] * (last + 1)
    for lag in range(first, last + 1):
        dot = sum(a * b for a, b in zip(centered, centered[lag:]))
        correlation[lag] = dot / math.sqrt(max(1e-12, energy[count - lag] * (energy[-1] - energy[lag])))
    width = max(1, int(sample_rate / 12000))
    smoothed = correlation.copy()
    for lag in range(first, last + 1):
        neighborhood = correlation[max(first, lag - width):min(last, lag + width) + 1]
        smoothed[lag] = sum(neighborhood) / len(neighborhood)
    peaks = [
        lag for lag in range(first + 1, last)
        if smoothed[lag - 1] < smoothed[lag] >= smoothed[lag + 1]
    ]
    threshold = max(0.42, 0.92 * max((smoothed[lag] for lag in peaks), default=0))
    for lag in peaks:
        if smoothed[lag] >= threshold:
            offset = peak_offset(*smoothed[lag - 1:lag + 2])
            return sample_rate / (lag + offset), correlation[lag]
    return None


def closure(samples: list[float], sample_rate: float = 48000) -> tuple[str, float, float, float, float]:
    rms = db(sum(value * value for value in samples) / len(samples))
    detected = period(samples, sample_rate) if rms > -49 else None
    if detected is None:
        return "insufficientSignal", 0, 0, 0, 0
    f0, rho = detected
    mean = sum(samples) / len(samples)
    spectrum = powers([value - mean for value in samples])
    bin_hz = sample_rate / 4096
    harmonics = []
    for harmonic in range(1, 9):
        position = harmonic * f0 / bin_hz
        if not 2 <= position < len(spectrum):
            harmonics.append(None)
            continue
        center = math.floor(position + 0.5)
        peak = max(range(max(1, center - 1), min(len(spectrum) - 2, center + 1) + 1),
                   key=spectrum.__getitem__)
        a, b, c = map(db, spectrum[peak - 1:peak + 2])
        harmonics.append(b - 0.25 * (a - c) * peak_offset(a, b, c) - 20 * math.log10(4095 / 4))
    low, brilliance, harmonic_power, noise_power = 0.0, 0.0, 0.0, 0.0
    for index in range(1, min(len(spectrum) - 1, int(5000 / bin_hz)) + 1):
        hz, value = index * bin_hz, spectrum[index]
        if hz < 2000:
            low += value
        else:
            brilliance += value
        if hz < 70:
            continue
        harmonic = round(hz / f0)
        if harmonic >= 1 and abs(hz - harmonic * f0) <= min(1.55 * bin_hz, 0.22 * f0):
            harmonic_power += value
        else:
            noise_power += value
    tilt = db(low / max(brilliance, 1e-12))
    rho = min(rho, 0.999)
    spectral_hnr = db(harmonic_power / max(noise_power, 1e-12))
    hnr = 0.65 * db(rho / (1 - rho)) + 0.35 * spectral_hnr
    h1, h2 = harmonics[:2]
    if h1 is None or h2 is None:
        return "insufficientSignal", 0, 0, 0, 0
    difference = h1 - h2
    if hnr < 3 or spectral_hnr < 1 or difference > 32:
        state = "insufficientSignal"
    elif difference > 8 or (hnr < 12 and difference > 2):
        state = "breathy"
    elif difference < -4 and hnr >= 10:
        state = "pressed"
    else:
        state = "balanced"
    return state, difference, hnr, f0, tilt


def vibrato(cents: list[float]) -> tuple[str, float, float, float]:
    """The uniform 50 Hz case of the timestamp resampler in VocalAcousticsAnalyzer."""
    rate = 50
    mid = (len(cents) - 1) / 2
    mean = sum(cents) / len(cents)
    x = [i - mid for i in range(len(cents))]
    trend = sum(t * (value - mean) for t, value in zip(x, cents)) / sum(t * t for t in x)
    residual = [value - mean - trend * t for t, value in zip(x, cents)]
    extent = math.sqrt(2 * sum(value * value for value in residual) / len(residual))
    if extent < 12:
        return "straightTone", 0, extent, 0
    spectrum = powers(residual, 512)
    bin_hz = rate / 512
    peak = max(range(math.ceil(2 / bin_hz), math.floor(18 / bin_hz) + 1), key=spectrum.__getitem__)
    offset = peak_offset(*map(db, spectrum[peak - 1:peak + 2]))
    fft_rate = (peak + offset) * bin_hz
    crossings = [
        (i - a / (b - a)) / rate
        for i, (a, b) in enumerate(zip(residual, residual[1:])) if a < 0 <= b
    ]
    periods = [b - a for a, b in zip(crossings, crossings[1:])]
    mean_period = sum(periods) / max(1, len(periods))
    crossing_rate = 1 / mean_period if mean_period > 0 else fft_rate
    variability = math.sqrt(sum((p - mean_period) ** 2 for p in periods) / len(periods)) / mean_period if periods else 1
    tonal_fraction = sum(spectrum[max(1, peak - 8):peak + 9]) / max(sum(spectrum[1:]), 1e-12)
    agreement = min(1, abs(fft_rate - crossing_rate) / 2)
    regularity = min(100, max(0, 100 * tonal_fraction * max(0, 1 - 2 * variability) * (1 - agreement)))
    measured = (fft_rate + crossing_rate) / 2 if len(periods) >= 3 and agreement < 0.5 else fft_rate
    if extent > 90 and regularity >= 45:
        state = "wideWobble"
    elif measured > 7.5 and regularity >= 45:
        state = "fastTremolo"
    elif 4.5 <= measured <= 7 and 30 <= extent <= 80 and regularity >= 60:
        state = "healthyVibrato"
    else:
        state = "irregular"
    return state, measured, extent, regularity


def synthesize(harmonics: list[float], noise: float) -> list[float]:
    seed, output = 91, []
    for i in range(4096):
        phase = 2 * math.pi * 234.375 * i / 48000
        tonal = sum(a * math.sin(phase * j) for j, a in enumerate(harmonics, 1))
        seed = (1_664_525 * seed + 1_013_904_223) & 0xFFFFFFFF
        output.append(tonal + noise * (2 * seed / 0xFFFFFFFF - 1))
    return output


def verify_dsp() -> None:
    swift = (ROOT / "PitchLab/Audio/VocalAcousticsAnalyzer.swift").read_text(encoding="utf-8")
    # Make formula edits visible to the independent reference fixtures.
    for formula in (
        "frameSize = 4_096", "0.5 - 0.5 * cos(", "0.92 * (peaks",
        "min(1.55 * binHz, 0.22 * fundamental)", "0.65 * periodicHNR + 0.35 * spectralHNR",
        "difference > 8 || (hnr < 12 && difference > 2)", "difference < -4 && hnr >= 10",
        "let rate = 50.0", "let binHz = rate / 512",
        "(4.5...7).contains(measuredRate)", "(30...80).contains(extent)",
    ):
        assert formula in swift, f"reference formula changed: {formula}"
    breathy = closure(synthesize([0.25, 0.055, 0.025], 0.22))
    balanced = closure(synthesize([0.25, 0.20, 0.095, 0.05], 0.035))
    pressed = closure(synthesize([0.14, 0.30, 0.20, 0.16, 0.12, 0.09, 0.06, 0.04], 0.018))
    assert [item[0] for item in (breathy, balanced, pressed)] == ["breathy", "balanced", "pressed"]
    assert breathy[1] > balanced[1] > pressed[1] and balanced[2] - breathy[2] > 8
    assert all(abs(item[3] - 234.375) < 2 for item in (breathy, balanced, pressed))
    assert breathy[4] < balanced[4]
    assert all(closure(frame)[0] == "insufficientSignal" for frame in (
        synthesize([], 0.25), synthesize([0.25], 0), [0.0] * 4096,
    ))
    for kind, difference, hnr, fundamental, _ in (breathy, balanced, pressed):
        print(f"PASS {kind:8} H1-H2={difference:+.2f} dB HNR={hnr:.2f} dB f0={fundamental:.2f} Hz")
    for expected, hz, amplitude in (
        ("healthyVibrato", 5.5, 45), ("fastTremolo", 9.5, 45),
        ("wideWobble", 5.5, 108), ("straightTone", 0, 0),
    ):
        trajectory = [20 * i / 50 + amplitude * math.sin(2 * math.pi * hz * i / 50) for i in range(101)]
        kind, measured, extent, regularity = vibrato(trajectory)
        assert kind == expected and abs(measured - hz) < 0.25 and abs(extent - amplitude) < 5
        if hz:
            assert regularity > 85
        print(f"PASS {kind:14} rate={measured:.2f} Hz extent={extent:.2f} cents regularity={regularity:.1f}")


def practice_pitch(samples: list[float], rate: float, previous: float | None = None) -> tuple[float | None, float]:
    data = samples[-4096:]
    count = len(data)
    if count < 1024:
        return None, 0
    mean = sum(data) / count
    data = [value - mean for value in data]
    energy = [0.0]
    for value in data:
        energy.append(energy[-1] + value * value)
    if energy[-1] / count <= 0.000004:
        return None, 0
    first, last = max(2, int(rate / 1000)), min(count // 2, int(rate / 80))
    half_width = max(1, int(rate / 12_000))
    raw = [0.0] * (last + 2 + half_width)
    for lag in range(first - 1 - half_width, last + 2 + half_width):
        dot = sum(left * right for left, right in zip(data, data[lag:]))
        raw[lag] = dot / math.sqrt(max(1e-12, energy[count - lag] * (energy[-1] - energy[lag])))
    correlations = [0.0] * (last + 2)
    for lag in range(first - 1, last + 2):
        neighbors = raw[lag - half_width:lag + half_width + 1]
        correlations[lag] = sum(neighbors) / len(neighbors)
    peaks = [lag for lag in range(first, last + 1)
             if correlations[lag - 1] < correlations[lag] >= correlations[lag + 1]]
    best = max((correlations[lag] for lag in peaks), default=0)
    floor = 0.72 if count >= 2048 else 0.76
    def frequency(lag: int) -> float:
        a, b, c = correlations[lag - 1:lag + 2]
        curvature = a - 2 * b + c
        offset = 0.5 * (a - c) / curvature if abs(curvature) > 1e-6 else 0
        return rate / (lag + offset)

    first_peak = next((lag for lag in peaks if correlations[lag] > floor and correlations[lag] >= 0.92 * best), None)
    if previous:
        for lag in peaks:
            if correlations[lag] <= 0.70 or correlations[lag] < 0.90 * best:
                continue
            if first_peak is not None and lag > 1.8 * first_peak and correlations[lag] <= correlations[first_peak] + 0.008:
                continue
            if abs(1200 * math.log2(frequency(lag) / previous)) <= 150:
                return frequency(lag), best
    return (frequency(first_peak) if first_peak is not None else None), best


def soft_voice(rate: float, noise_level: float) -> list[float]:
    seed = 21
    samples = []
    for index in range(4096):
        phase = 2 * math.pi * 220 * index / rate
        seed = (1_664_525 * seed + 1_013_904_223) & 0xFFFFFFFF
        noise = 2 * seed / 0xFFFFFFFF - 1
        samples.append(0.0034 * (math.sin(phase) + 0.22 * math.sin(2 * phase) + noise_level * noise))
    return samples


def verify_practice() -> None:
    detector = (ROOT / "PitchLab/Audio/PitchDetector.swift").read_text(encoding="utf-8")
    assert "static func detectPracticeVoice(" in detector, "practice onset detector missing"
    for rule in ("energy > 0.000_01", "peak > 0.87", "0.000_004", "0.72 : 0.76", "sampleRate / 12_000",
                 "0.92 * best", "0.90 * best", "1_200 * log2", "<= 150", "0.008"):
        assert rule in detector, f"pitch reference rule changed: {rule}"
    for rate in (44_100, 48_000):
        onset = soft_voice(rate, 0.67)
        for count in (1024, 2048, 4096):
            hz, correlation = practice_pitch(onset[:count], rate)
            assert hz is not None and abs(hz - 220) < 4 and 0.77 < correlation < 0.80, (rate, count, hz, correlation)
            assert practice_pitch([0.0] * count, rate)[0] is None
        marginal = soft_voice(rate, 0.74)
        assert practice_pitch(marginal[:1024], rate)[0] is None
        extended, _ = practice_pitch(marginal[:1024], rate, previous=220)
        assert extended is not None and abs(extended - 220) < 4
        hz, correlation = practice_pitch(marginal[:2048], rate)
        assert hz is not None and abs(hz - 220) < 4 and 0.72 < correlation < 0.76
        phases = [2 * math.pi * 220 * index / rate for index in range(4096)]
        for fundamental, expected, previous in ((0.22, 220, None), (0.12, 440, None),
                                                (0.12, 220, 220), (0.0, 440, 220)):
            source = [fundamental * math.sin(p) + math.sin(2 * p) for p in phases]
            hz, _ = practice_pitch(source, rate, previous)
            assert hz is not None and abs(hz - expected) < 4, (rate, fundamental, previous, hz)
    print("PASS practice soft onsets, short-window threshold, octave selection, continuity and silence at 44.1 and 48 kHz")


def verify_capture_and_cue() -> None:
    capture = (ROOT / "PitchLab/Audio/MicrophonePitchService.swift").read_text(encoding="utf-8")
    frames = (ROOT / "PitchLab/Audio/VocalFrameSnapshot.swift").read_text(encoding="utf-8")
    player = (ROOT / "PitchLab/Audio/TonePlayer.swift").read_text(encoding="utf-8")
    renderer = (ROOT / "PitchLab/Audio/ToneSequenceRenderer.swift").read_text(encoding="utf-8")
    for contract in ("hopSize = 1_024", "firstWindow = 2_048", "windowSize = 4_096", "detectPracticeVoice"):
        assert contract in frames, f"practice frame rule changed: {contract}"
    for contract in ("bufferSize: AVAudioFrameCount(PracticeVoiceFrameProcessor.hopSize)", "isPrewarmed",
                     "systemUptime", "consumePreRollFrames(maxAge:", "- 0.24"):
        assert contract in capture, f"capture contract changed: {contract}"
    assert "engine.stop()" not in player.split("func stopPhrase()", 1)[1].split("\n    }", 1)[0]
    assert "allowBluetoothHFP" in player and "session.category == .playAndRecord" in player

    rate = 48_000
    ring = deque(maxlen=4096)
    windows = []
    for index in range(6144):
        ring.append(index)
        if (index + 1) % 1024 == 0 and len(ring) >= 2048:
            windows.append((ring[0], ring[-1], len(ring)))
    assert windows == [(0, 2047, 2048), (0, 3071, 3072), (0, 4095, 4096),
                       (1024, 5119, 4096), (2048, 6143, 4096)]
    hum = [0.0034 * math.sin(2 * math.pi * 220 * i / rate) for i in range(1024)]
    assert practice_pitch([0] * 3072 + hum, rate)[0] is None
    assert abs((practice_pitch(hum, rate)[0] or 0) - 220) < 4
    print("PASS 1,024-frame hops, 2,048-frame start, sliding history and soft onset after warm silence")

    for envelope in ("duration: Double = 0.32", "min(0.012, duration / 4)", "exp(-5 * releasePosition)",
                     "sin(2 * phase)", "sin(3 * phase)"):
        assert envelope in renderer, f"cue envelope changed: {envelope}"
    duration, rate = 0.32, 44_100
    for midi in (48, 60):
        hz = 440 * 2 ** ((midi - 69) / 12)
        samples = []
        for i in range(round(duration * rate)):
            time = i / rate
            phase = 2 * math.pi * hz * time
            release = max(0, (time - (duration - 0.085)) / 0.085)
            tail = max(0, (math.exp(-5 * release) - math.exp(-5)) / (1 - math.exp(-5)))
            envelope = min(1, time / 0.012) * math.exp(-2 * time) * tail
            tone = math.sin(phase) + 0.25 * math.exp(-3 * time) * math.sin(2 * phase)
            tone += 0.10 * math.exp(-7 * time) * math.sin(3 * phase)
            samples.append(0.72 * envelope * tone)
        assert samples[0] == 0 and abs(samples[-1]) < 0.0001
        assert len(samples) == 14_112 and 0.5 < max(map(abs, samples)) < 1
        middle = samples[rate // 100 * 4:rate // 5]
        amplitudes = [abs(sum(value * cmath.exp(-2j * math.pi * harmonic * hz * i / rate)
                              for i, value in enumerate(middle))) for harmonic in (1, 2, 3)]
        assert amplitudes[0] > amplitudes[1] > amplitudes[2] > 0.025 * amplitudes[0]
    print("PASS C3/C4 cue duration, attack, release, headroom and audible upper harmonics")


def verify_placement_and_flow() -> None:
    practice = ROOT / "PitchLab/Features/Practice"
    coach = (practice / "VocalPlacementCoach.swift").read_text(encoding="utf-8")
    view = (practice / "VocalPracticeView.swift").read_text(encoding="utf-8")
    model = (practice / "PhrasePracticeViewModel.swift").read_text(encoding="utf-8")
    session = (practice / "SelfPacedPracticeSession.swift").read_text(encoding="utf-8")
    for rule in ("span >= 8", "position < 0.35", "position < 0.68", "position <= 0.85",
                 "..<57", "57...63", "64...68", "leap >= 5", "leap <= -5", "abs(cents) <= 28", "abs(cents) <= 50"):
        assert rule in coach, f"placement rule changed: {rule}"

    def zone(midi: int, low: int = 0, high: int = 0) -> int:
        if high - low < 8:
            return sum(midi >= split for split in (57, 64, 69))
        position = (midi - low) / (high - low)
        return sum((position >= 0.35, position >= 0.68, position > 0.85))

    assert [zone(midi) for midi in (56, 57, 63, 64, 68, 69)] == [0, 1, 1, 2, 2, 3]
    assert [zone(midi, 48, 68) for midi in (54, 55, 61, 62, 65, 66)] == [0, 1, 1, 2, 2, 3]
    assert zone(64, 62, 69) == 2
    assert "stablePitchDuration = 0.25" in session and "maxMicroDropout: TimeInterval = 0.08" in session
    assert "self.stablePitchSince = stablePitchSince + gap" in session and "var holdProgress: Double" in session
    assert math.isclose((1.15 - 1.0) / 0.25, 0.6) and 1.21 <= 1.15 + 0.08 < 1.26
    assert 1.26 - (1.0 + (1.21 - 1.15)) < 0.25 <= 1.32 - (1.0 + (1.21 - 1.15))
    for rule in ("consumePreRollFrames(maxAge: 0.22)", "guardSpeakerAudio(for: 0.38)", "now >= echoGuardUntil",
                 "frame.time >= echoGuardUntil", "microphone.framePublisher.sink", "microphone.pitchPublisher.sink"):
        assert rule in model, f"practice timing contract changed: {rule}"
    frame_handler = model.split("private func receiveFrame(", 1)[1].split("private func receivePitch(", 1)[0]
    assert "session.observe(" not in frame_handler

    cue_keys = {"导音提示", "自动进音", "听本音", "稳定音准", "与目标音的偏差", "发声位置导航", "先听导音，结束后轻轻起唱"}
    coach_keys = set(re.findall(r'AppLanguageStore\.localized\("([^"]+)"\)', coach))
    for locale in ("en", "zh-Hans"):
        strings = read_strings(ROOT / "PitchLab" / f"{locale}.lproj/Localizable.strings")
        assert cue_keys | coach_keys <= strings.keys(), locale
    assert "for index in indices" in view and "else if readings.isEmpty" not in view
    assert re.search(r'Text\(targetName\)[^\n]+\n\s+\.accessibilityIdentifier\("practice-target-note"\)', view)
    assert '"self-paced-mode-picker"' in view and '"self-paced-note-strip"' in view
    assert re.search(r'if practiceMode == \.noteByNote \{\s*Button\("下一个音"\)', view)
    print("PASS register boundaries, micro-dropout timing, pre-roll and echo guard wiring, localization and UI contracts")


if __name__ == "__main__":
    verify_project()
    verify_dsp()
    verify_practice()
    verify_capture_and_cue()
    verify_placement_and_flow()
