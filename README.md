# Music Tape

Pemutar musik lokal iOS — Swift + SwiftUI, tanpa akun, tanpa cloud, tanpa jailbreak.
Tampilan mengikuti Apple Music (dark), audio diproses lewat `AVAudioEngine` dengan
EQ 10-band, bass boost ber-limiter, reverb, delay, dan latar Now Playing berupa
shader Metal yang bereaksi ke bass.

Target: iOS 17+, iPhone, portrait. Build menghasilkan **unsigned IPA** siap sideload.

## v1.2.0

Lirik offline, antrean editable/persisten, gapless/crossfade, preset sendiri,
meter headroom, loudness, dan bypass. Tombol lirik langsung di Now Playing;
mode transisi ada di panel EQ/DSP. Rincian: [release notes](RELEASE_NOTES_v1.2.0.md).
Tes otomatis dan checklist iPhone: [TESTING.md](TESTING.md).

---

## Build

Butuh macOS + Xcode 15/16 dan `xcodegen` (`brew install xcodegen`).

```bash
cd music-tape
./build_ipa.sh
# -> ../dist/MusicTape-unsigned.ipa
```

Script-nya menjalankan tiga hal yang bisa juga dijalankan manual:

```bash
xcodegen generate --spec project.yml

xcodebuild build \
  -project MusicTape.xcodeproj -scheme MusicTape -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

python3 scripts/pack_ipa.py pack \
  build/DerivedData/Build/Products/Release-iphoneos/MusicTape.app \
  ../dist/MusicTape-unsigned.ipa
python3 scripts/pack_ipa.py verify ../dist/MusicTape-unsigned.ipa \
  --expect-bundle-id dev.zakif.musictape
```

`pack_ipa.py` membungkus `Payload/MusicTape.app`, memaksa `0755` pada binary utama
dan setiap `.dylib`, memakai timestamp ZIP tetap (reproducible), lalu memverifikasi
integritas zip, `Info.plist`, Mach-O `arm64`, dan menolak build setting `$(...)`
yang belum terekspansi.

CI: `.github/workflows/ios.yml` (repo ini) atau `.github/workflows/music-tape.yml`
(jika dijalankan dari root workspace). Workflow repo memakai `macos-15-intel`,
menjalankan tujuh suite Swift, lalu build/verify IPA. Publikasi hanya setelah sukses di main.

Install: AirDrop / AltStore / Sideloadly / TrollStore. Bundle id
`dev.zakif.musictape`, unsigned, tanpa entitlement khusus.

---

## Struktur

```
App/
  Info.plist                     UIBackgroundModes=audio, UTI FLAC/OGG, file sharing
  LaunchScreen.storyboard
  Assets.xcassets/AppIcon.appiconset/
  Sources/
    AppEntry.swift               @main, appearance, RootView, ScreenMetrics
    DesignSystem.swift           token warna/tipe/metrik, Motion, haptics, material
    Models.swift                 Track, AlbumGroup, ArtistGroup, Playlist, quality
    LibraryStore.swift           snapshot JSON, bookmark, impor, playlist, search
    Artwork.swift                cache artwork, palette 4 warna, ImportEngine
    MetadataReader.swift         parser ID3/FLAC/MP4/WAV/AIFF/CAF/Ogg (Foundation only)
    AudioEngine.swift            graph AVAudioEngine + 11 band EQ + limiter
    AudioAnalyzer.swift          FFT radix-2, 44 band, bass energy
    EQSettings.swift             preset, persistensi, model DSP
    PlaybackController.swift     queue, transport, Now Playing, remote command
    PlayerSurface.swift          morph mini→full, spring animator, shader background
    Components.swift             artwork, scrubber, spectrum, tab bar, header
    Screens.swift                Beranda, Perpustakaan, Lagu, Album, Artis, Playlist
    SearchView.swift             pencarian lokal + riwayat
    Sheets.swift                 panel DSP, antrean, info/lirik
    DocumentPicker.swift         UIDocumentPicker (folder & multi-file)
    VorbisBridge.h/.m            C surface untuk stb_vorbis
    VorbisDecoder.swift          stream Ogg → AVAudioPCMBuffer
    stb_vorbis.c                 decoder Vorbis, public domain (v1.25)
    FluidMesh.metal              shader mesh fluida
scripts/
  pack_ipa.py                    pack/verify/unpack IPA
  make_icon.py                   ikon 1024 (Pillow, fallback stdlib)
```

Arsitektur: satu `LibraryStore` (data + bookmark), satu `PlaybackController`
(queue + transport + Now Playing), satu `AudioEngineService` (graph audio), dan
view SwiftUI yang membaca `@EnvironmentObject`. Tidak ada singleton global untuk
state musik; `ArtworkStore` hanya cache disk/memori.

---

## File & metadata

- Impor folder atau multi-file lewat `UIDocumentPicker` dengan `asCopy: true` dan
  daftar tipe eksplisit (`audio`, `mp3`, `wav`, `aiff`, `mpeg4Audio`, `flac`, `ogg`,
  `opus`, `m4a`, `alac`, `caf`, …). Hasil pick di-**salin ke `Documents/Music/`**
  aplikasi, lalu tag dibaca dari salinan itu — jadi tidak ada lagi file yang hilang
  karena iOS mencabut akses security-scoped begitu picker ditutup. Satu sumber
  "Music Tape" menaungi semua salinan, dan `resolveURL` tetap punya fallback ke
  direktori itu kalau bookmark basi. Konsekuensinya: file tersimpan dua kali di
  device (asli + salinan aplikasi).
- Tag dibaca langsung dari byte file (tanpa AVFoundation): ID3v2.2/2.3/2.4 + APIC,
  FLAC VORBIS_COMMENT + PICTURE + STREAMINFO, MP4/M4A `ilst` + `stsd` (alac/mp4a),
  RIFF/WAV `fmt ` + `INFO` + id3, AIFF `COMM` (80-bit extended), CAF `desc`,
  Ogg/Opus comment header + `METADATA_BLOCK_PICTURE`.
- `AVAudioFile` menimpa sample rate/durasi hasil parser karena itu nilai hasil
  decode sebenarnya.
- Artwork disimpan apa adanya (byte asli, tanpa re-encode), di-cache per
  album+artis. Palet 4 warna diekstrak sekali saat impor dan disimpan di track.
- Badge kualitas: `LOSSLESS` (≤48 kHz, ≤16-bit), `HI-RES` (>48 kHz atau >16-bit).

| Format | Decoder | Lossless |
|---|---|---|
| FLAC | AVFoundation (iOS 11+) | ya |
| ALAC / M4A | AVFoundation | ya |
| WAV / AIFF / CAF | AVFoundation | ya |
| MP3 / AAC | AVFoundation | tidak |
| OGG Vorbis | stb_vorbis (vendored) | tidak |

Ogg di-decode bertahap (16384 frame/buffer, maksimal 4 buffer per deck) supaya seek dan
memori tetap wajar. File `.opus` tidak didukung stb_vorbis dan muncul sebagai
"format tidak didukung" — bukan crash.

---

## Audio

Graph:

```
dua player ─(format file)─> dua mixer konversi ─> preMixer stereo ─> EQ 11 band ─> reverb
   ─> delay ─> peak limiter ─> mainMixer ─> output
```

`preMixer` mengonversi format apa pun (mono, 96 kHz, float Vorbis) ke satu format
proses, jadi tidak ada unit efek yang menerima sample rate yang tidak didukung.
Sepuluh band parametrik (32 Hz … 16 kHz, ±12 dB) plus satu low shelf 80 Hz untuk
bass boost. Headroom otomatis mengurangi gain sebelum filter berdasarkan boost
tertinggi ditambah shelf; preamp pengguna diterapkan di titik yang sama.
AUPeakLimiter tetap menjadi pengaman output. Ini bukan jaminan true-peak bebas klip.
Loudness mengikuti volume aplikasi × sistem, bukan kalibrasi SPL.

- `AVAudioSession`: `.playback`, mode `.default`, opsi AirPlay + Bluetooth A2DP,
  aktif saat controller dibuat. `UIBackgroundModes = audio`.
- `MPNowPlayingInfoCenter`: judul, artis, album, artwork, durasi, elapsed, rate.
- `MPRemoteCommandCenter`: play, pause, toggle, next, previous, seek; headset dan
  Bluetooth ikut lewat command center yang sama.
- Interupsi telepon dan route change ditangani (pause saat interupsi, resume
  pengguna melanjutkan sendiri setelah interupsi/cabut headset).

---

## Motion

- `SpringAnimator` (CADisplayLink, 60–120 Hz) memegang nilai presentasi dan
  kecepatan. Drag memakai `track()` 1:1, release memakai `animate(to:velocity:)`
  dengan kecepatan jari, dan grab berikutnya membaca nilai on-screen — jadi
  membalik arah di tengah animasi tidak pernah melompat.
- Mini player dan Now Playing adalah **satu container**: rect, radius sudut,
  ukuran artwork, dan shadow diinterpolasi dari satu nilai `morph` 0…1. Ini yang
  membuat drag terasa menempel; `matchedGeometryEffect` dengan dua tree terpisah
  tidak bisa diinterupsi di tengah drag, jadi dipakai di tempat yang tepat
  (pil tab dan segmented search), bukan untuk player.
- Shader `musicTapeFluid` (Metal, `.colorEffect`) menggambar empat warna palet
  dengan domain warp, vignette, dan grain; energi bass dari FFT menambah
  amplitudo dan lift warna. Pergantian lagu = cross-dissolve 1.2 s.
- Play/pause: artwork scale 1.0 ↔ 0.86 dengan spring + glow, ikon memakai
  `.contentTransition(.symbolEffect(.replace))`.
- Micro-interaction: `PressableStyle` (0.88) + `UIImpactFeedbackGenerator`,
  scrubber menebal saat disentuh, `.symbolEffect(.variableColor.iterative)` pada
  indikator lagu aktif, `.scrollTransition` pada grid album, header album
  stretchy, dan `contextMenu` native (lift + blur + haptic sistem).

---

## Catatan

- IPA tidak bisa dikompilasi di mesin ini (Windows). Proyek, plist, storyboard,
  ikon, dan script sudah lengkap; build pertama terjadi di macOS atau CI.
- `stb_vorbis.c` ikut dalam target dan dikompilasi sekali lewat `VorbisBridge.m`
  (bridging header hanya mengekspos tiga fungsi C).
- Semua label UI memakai bahasa Indonesia mengikuti referensi: Beranda,
  Perpustakaan, Daftar Putar, Artis, Album, Lagu, Tidak Diputar.
