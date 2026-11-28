"""Check the Windows worktree and numerical DSP without Apple SDK dependencies."""

from __future__ import annotations

import cmath
import math
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ALLOWED_IMPORTS = {
    "Accelerate", "AVFoundation", "Charts", "Combine", "CoreGraphics",
    "Foundation", "FoundationXML", "PDFKit", "PhotosUI", "StoreKit",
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
    else:
        assert not {"PitchLab", "XCTest"} & set(imports), f"{name}: test dependency in app"


def verify_project() -> None:
    files = sorted((ROOT / "PitchLab").rglob("*.swift")) + sorted((ROOT / "PitchLabTests").rglob("*.swift"))
    assert files, "no Swift sources"
    for path in files:
        check_swift(path.read_text(encoding="utf-8-sig"), path.relative_to(ROOT).as_posix())
    print(f"PASS Swift lexical delimiters, strings and imports ({len(files)} files)")

    project = (ROOT / "project.yml").read_text(encoding="utf-8")
    workflow = (ROOT / ".github/workflows/ios.yml").read_text(encoding="utf-8")
    app = (ROOT / "PitchLab/App/PitchLabApp.swift").read_text(encoding="utf-8")
    tabs = (ROOT / "PitchLab/ContentView.swift").read_text(encoding="utf-8")
    assert "@main" in app and "ContentView()" in app
    assert tabs.count(".tabItem") == 5
    destinations = ("AcademyHomeView", "PitchView", "PianoView", "QuizView", "PracticeView")
    for name in destinations:
        assert f"{name}()" in tabs and any(p.name == f"{name}.swift" for p in files), name
    assert "PracticeGate { PitchView() }" in tabs and "PracticeGate { PianoView() }" in tabs
    quiz = (ROOT / "PitchLab/Features/Quiz/QuizView.swift").read_text(encoding="utf-8")
    home = (ROOT / "PitchLab/Features/Academy/AcademyHomeView.swift").read_text(encoding="utf-8")
    practice = (ROOT / "PitchLab/Features/Practice/PracticeView.swift").read_text(encoding="utf-8")
    assert "GradedExamView()" in quiz and "PracticeGate {" in quiz
    assert "SupportSettingsButton()" in home and "SupportSettingsButton()" in practice
    assert "VocalAssessmentView()" in home
    assert "IPHONEOS_DEPLOYMENT_TARGET: 17.0" in project and "SWIFT_VERSION: 5.0" in project
    for target in ("PitchLab", "PitchLabTests", "PitchLabUITests"):
        assert re.search(rf"^  {target}:\n(?:    .+\n)*?    sources: \[{target}\]$", project, re.M), target
    assert "excludes:" not in project
    packages = project.split("packages:\n", 1)[1].split("\ntargets:", 1)[0]
    assert re.findall(r"^  (\w+):", packages, re.M) == ["ZIPFoundation"]
    assert "feat/vocal-mastery-suite" in workflow and "xcodegen generate" in workflow

    plist_path = ROOT / "PitchLab/Info.plist"
    usage = re.search(r"^        NSMicrophoneUsageDescription: (.+)$", project, re.M)
    assert usage and "vocal acoustics" in usage[1] and "on your device" in usage[1]
    assert "UILaunchScreen: {}" in project and "path: PitchLab/Info.plist" in project
    assert "CFBundleDocumentTypes:" in project and "UTImportedTypeDeclarations:" in project
    assert all(f"[{ext}]" in project for ext in ("svp", "musicxml", "mxl", "lrc"))
    for locale in ("en", "zh-Hans"):
        directory = ROOT / "PitchLab" / f"{locale}.lproj"
        localized_plist = (directory / "InfoPlist.strings").read_text(encoding="utf-8")
        assert re.search(r'^"NSMicrophoneUsageDescription" = ".+";$', localized_plist, re.M)
        assert '"学院" =' in (directory / "Localizable.strings").read_text(encoding="utf-8")
    if plist_path.exists():
        with plist_path.open("rb") as handle:
            plist = plistlib.load(handle)
        assert plist["NSMicrophoneUsageDescription"] == usage[1]
        assert "UILaunchScreen" in plist and plist["CFBundleDocumentTypes"] and plist["UTImportedTypeDeclarations"]
    print("PASS five tabs, routes, XcodeGen sources, CI branch and Info.plist inputs")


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


if __name__ == "__main__":
    verify_project()
    verify_dsp()
