#!/usr/bin/env python3
"""開始前の数え下げの音を作る（標準のモジュールと afconvert だけを使う）。

使い方：python3 ios/tools/make-countdown-sounds.py
  mt_pre3.caf    3分前：やわらかい2音
  mt_count60.caf 1分前から29.5秒：毎秒の時報
  mt_count30.caf 30秒前から29.5秒：残り10秒から高く強く
  mt_start.caf   0秒：開始の長い音と、2音の結び
通知の音は30秒を超えると標準の音に置き換わるので、29.5秒で切る。
名前を変えずに音を作り直したら、アプリの CountdownPlan.soundVersion も増やす（予約済みのアラームを作り直すため）。
"""
import array, math, os, subprocess, tempfile, wave

RATE = 22_050
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "MyTime", "Sounds")


def silence(seconds):
    return [0.0] * int(RATE * seconds)


def tone(buf, at, freq, length, level, decay=0.0, overtone=0.12):
    """buf の at 秒に、立ち上がり・立ち下がりをなめらかにした音を足す"""
    start, n = int(at * RATE), int(length * RATE)
    fade_in, fade_out = int(0.004 * RATE), int(min(0.03, length / 3) * RATE)
    for i in range(n):
        if start + i >= len(buf):
            break
        t = i / RATE
        env = min(1.0, i / fade_in, (n - i) / fade_out) * math.exp(-decay * t)
        w = 2 * math.pi * freq * t
        buf[start + i] += level * env * (math.sin(w) + overtone * math.sin(2 * w)) / (1 + overtone)


def write(name, buf):
    pcm = array.array("h", (int(max(-1.0, min(1.0, x)) * 32_000) for x in buf))
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "a.wav")
        with wave.open(wav, "wb") as f:
            f.setnchannels(1); f.setsampwidth(2); f.setframerate(RATE)
            f.writeframes(pcm.tobytes())
        subprocess.run(["afconvert", "-f", "caff", "-d", "LEI16@22050", "-c", "1", wav, os.path.join(OUT, name)], check=True)


def pre3():
    b = silence(1.8)
    tone(b, 0.00, 659.3, 0.7, 0.42, decay=4)
    tone(b, 0.32, 880.0, 1.3, 0.42, decay=3)
    return b


def count60():
    b = silence(29.5)
    for s in range(30):                      # 残り60〜31秒
        round_second = s % 10 == 0           # 60・50・40秒は少し高く
        tone(b, s, 880.0 if round_second else 440.0, 0.10, 0.34 + 0.10 * s / 29)
    return b


def count30():
    b = silence(29.5)
    for s in range(30):
        left = 30 - s
        if left > 10:
            tone(b, s, 880.0 if left % 10 == 0 else 440.0, 0.10, 0.46 + 0.14 * s / 19)
        else:
            tone(b, s, 880.0, 0.17, 0.82 + 0.015 * (10 - left), overtone=0.3)
            if left <= 3:                    # 最後の3秒は半拍も打つ
                tone(b, s + 0.5, 880.0, 0.08, 0.6, overtone=0.3)
    return b


def start():
    b = silence(4.0)
    tone(b, 0.0, 1760.0, 1.5, 0.85, decay=1.2, overtone=0.15)
    tone(b, 1.6, 1046.5, 0.9, 0.5, decay=3)
    tone(b, 1.9, 1318.5, 2.0, 0.55, decay=2.2)
    return b


if __name__ == "__main__":
    for name, make in [("mt_pre3.caf", pre3), ("mt_count60.caf", count60), ("mt_count30.caf", count30), ("mt_start.caf", start)]:
        write(name, make())
        print(name, os.path.getsize(os.path.join(OUT, name)))
