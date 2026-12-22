import base64, glob, os, re, subprocess, time, traceback
import numpy as np, soundfile as sf, sherpa_onnx as so, librosa
EN = ["Which app do you want, Instagram or WhatsApp?",
      "Done! I opened the camera, and I'll take the photo in ten seconds.",
      "It's sunny in Amman today, around fifteen degrees. Want me to do anything else?"]
AR = ["أَيَّ تَطْبِيقٍ تُرِيدُ، إِنِسْتِغْرَامْ أَمْ وَاتْسَابْ؟",
      "تَمَّ! فَتَحْتُ الْكَامِيرَا، وَسَأَلْتَقِطُ الصُّورَةَ بَعْدَ عَشْرِ ثَوَانٍ.",
      "الطَّقْسُ الْيَوْمَ فِي عَمَّانَ مُشْمِسٌ، وَدَرَجَةُ الْحَرَارَةِ خَمْسَ عَشْرَةَ دَرَجَةً. هَلْ تُرِيدُ شَيْئًا آخَرَ؟"]
bare = lambda t: re.sub("[\u064b-\u0652\u0670]", "", t)
os.makedirs("out", exist_ok=True)
S = "sherpa-onnx-supertonic-3-tts-int8-2026-05-11/"
M = so.OfflineTtsModelConfig
def engine(**kw):
    c = so.OfflineTtsConfig(model=M(num_threads=4, provider="cpu", **kw), max_num_sentences=1)
    assert c.validate(); return so.OfflineTts(c)
def save(name, tts, texts, lang, make):
    try:
        parts, sr, t0 = [], tts.sample_rate, time.time()
        for t in texts:
            a = make(tts, t); x = np.asarray(a.samples, np.float32); sr = a.sample_rate
            parts += [librosa.effects.trim(x, top_db=45)[0], np.zeros(int(sr * .45), np.float32)]
        x = np.concatenate(parts); took = time.time() - t0
        x = x / max(1e-6, np.abs(x).max()) * .89
        sf.write(f"out/{name}.wav", x, sr); print("MADE", name, f"{len(x)/sr:.1f}s in {took:.1f}s", sr, flush=True)
    except Exception: print("FAILED", name); traceback.print_exc()
def gen(sid, steps, lang, speed):
    def make(t, text):
        g = so.GenerationConfig(); g.sid = sid; g.num_steps = steps; g.speed = speed; g.extra["lang"] = lang
        return t.generate(text, g)
    return make
try:
    st = engine(supertonic=so.OfflineTtsSupertonicModelConfig(duration_predictor=S+"duration_predictor.int8.onnx", text_encoder=S+"text_encoder.int8.onnx",
        vector_estimator=S+"vector_estimator.int8.onnx", vocoder=S+"vocoder.int8.onnx", tts_json=S+"tts.json", unicode_indexer=S+"unicode_indexer.bin", voice_style=S+"voice.bin"))
    for sid in range(10):
        save(f"st-en-{sid}", st, EN, "en", gen(sid, 16, "en", 1.0))
        save(f"st-ar-{sid}", st, [bare(t) for t in AR], "ar", gen(sid, 16, "ar", 1.0))
        save(f"st-arv-{sid}", st, AR, "ar", gen(sid, 16, "ar", 1.0))
except Exception: traceback.print_exc()
try:
    N = "nabra-82m-arabic-int8/"
    nb = engine(kokoro=so.OfflineTtsKokoroModelConfig(model=N+"model.int8.onnx", voices=N+"voices.bin", tokens=N+"tokens.txt", data_dir=N+"espeak-ng-data", lang="ar"))
    save("nabra-arv", nb, AR, "ar", lambda t, x: t.generate(text=x, sid=0, speed=1.0))
    save("nabra-ar", nb, [bare(t) for t in AR], "ar", lambda t, x: t.generate(text=x, sid=0, speed=1.0))
except Exception: traceback.print_exc()
try:
    K = "kokoro-multi-lang-v1_0/"
    kk = engine(kokoro=so.OfflineTtsKokoroModelConfig(model=K+"model.onnx", voices=K+"voices.bin", tokens=K+"tokens.txt", data_dir=K+"espeak-ng-data", lexicon=K+"lexicon-us-en.txt", lang="en-us"))
    for n, sid in dict(bella=2, heart=3, nicole=6, sarah=9, fenrir=14, michael=16, puck=18).items():
        save(f"kokoro-en-{n}", kk, EN, "en", lambda t, x, s=sid: t.generate(text=x, sid=s, speed=1.0))
except Exception: traceback.print_exc()
try:
    P = glob.glob("sherpa-onnx-pocket-tts*/")[0]; print(os.listdir(P), glob.glob(P+"test_wavs/*"))
    f = lambda k: [x for x in glob.glob(P+"*.onnx") if k in x][0]
    pk = engine(pocket=so.OfflineTtsPocketModelConfig(lm_flow=f("lm_flow"), lm_main=f("lm_main"), encoder=f("encoder"), decoder=f("decoder"), text_conditioner=f("text_conditioner"),
        vocab_json=P+"vocab.json", token_scores_json=P+"token_scores.json"))
    for w in glob.glob(P+"test_wavs/*.wav"):
        ref, rsr = sf.read(w, dtype="float32")
        def make(t, x):
            g = so.GenerationConfig(); g.reference_audio = ref if ref.ndim == 1 else ref[:, 0]; g.reference_sample_rate = rsr; g.num_steps = 5; return t.generate(x, g)
        save("pocket-en-" + os.path.basename(w)[:-4], pk, EN, "en", make)
except Exception: traceback.print_exc()

# Nobody here can listen, so measure: what a speech recognizer understands, how natural a quality model finds it, and the pitch.
from faster_whisper import WhisperModel
from speechmos import dnsmos
w = WhisperModel("large-v3-turbo", device="cpu", compute_type="int8")
fold = lambda t: re.sub("[^\\w ]", "", bare(t).lower().translate(str.maketrans("أإآةى", "اااهي"))).split()
def wer(a, b):
    d = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        p, d[0] = d[0], i
        for j, y in enumerate(b, 1): p, d[j] = d[j], min(d[j] + 1, d[j-1] + 1, p + (x != y))
    return d[-1] / max(1, len(a))
for p in sorted(glob.glob("out/*.wav")):
    n = os.path.basename(p)[:-4]
    try:
        x, _ = librosa.load(p, sr=16000); ar = "-ar" in n
        q = dnsmos.run(np.clip(x, -1, 1), 16000)
        f0 = librosa.yin(x, fmin=65, fmax=400, sr=16000); rms = librosa.feature.rms(y=x, frame_length=2048)[0]; k = min(len(f0), len(rms)); v = f0[:k][rms[:k] > rms.max()*.2]
        text = " ".join(s.text.strip() for s in w.transcribe(p, language="ar" if ar else "en", beam_size=3)[0])
        ref = " ".join(AR if ar else EN)
        print(f"SCORE {n} wer={wer(fold(ref), fold(text)):.2f} mos={q['ovrl_mos']:.2f} sig={q['sig_mos']:.2f} f0={np.median(v):.0f} spread={np.std(12*np.log2(v/np.median(v))):.1f} | {text}", flush=True)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", p, "-af", "loudnorm=I=-16:TP=-1.5", "-ac", "1", "-ar", "44100", "-b:a", "80k", f"out/{n}.mp3"], check=True)
        b = base64.b64encode(open(f"out/{n}.mp3", "rb").read()).decode()
        for i in range(0, len(b), 50000): print("SOUND", n, i // 50000, b[i:i+50000], flush=True)
    except Exception: print("FAILED", n); traceback.print_exc()
