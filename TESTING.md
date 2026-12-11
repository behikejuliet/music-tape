# Verifikasi v1.2

## Otomatis pada macOS CI
`python3 scripts/run_tests.py` mengompilasi dan menjalankan tujuh executable Swift:
1. LRC/plain text, timestamp berulang/urutan, offset, invalid input.
2. EQ versi lama, loudness/bypass, headroom, preset simpan/duplikat/hapus/persistensi.
3. Meter stereo sample peak, klip lengket, reset.
4. Hapus/pindah antrean dengan duplikat, multi-select, indeks invalid.
5. Snapshot antrean: JSON round-trip, posisi, occurrence duplikat, file/library hilang.
6. Mode transisi, batas 1–12 detik, lagu pendek, pasangan gain linear, round-trip.
7. AudioDeck nyata dengan engine manual-render: native CAF PCM, batas dua player,
   seek, pause, clear, dan file hilang. Dependensi decoder Vorbis pada harness ini
   adalah stub, bukan tes decode OGG dan bukan tes penuh AudioEngineService.

Workflow kemudian membangun Release iOS unsigned dan memeriksa ZIP, plist, versi,
bundle ID, serta Mach-O arm64. Tidak ada tes otomatis yang menyatakan audio sudah
terdengar sempurna di perangkat.

## Checklist iPhone setelah sideload
- Impor ulang MP3, FLAC 16/24-bit, WAV, M4A dan OGG. Putar, cari lagu, buka playlist.
- Lirik: `.lrc` multi-timestamp/offset dan `.txt`; ganti file, tutup/buka, seek baris,
  geser timing, file kosong/rusak, ganti lagu saat layar lirik terbuka.
- Antrean duplikat: putar berikutnya/tambah, drag, swipe, bersihkan tanpa mematikan
  lagu aktif, shuffle tidak mengubah riwayat/lagu aktif, repeat satu/semua.
- Jeda lalu tutup aplikasi dan buka lagi: urutan/lagu/posisi pulih dalam keadaan jeda.
  Hapus file lewat Files dan pastikan pesan dapat dipahami, tidak memutar lagu lama.
- Gapless: dua WAV/FLAC yang disambung dari satu rekaman, dahulu sample rate sama,
  lalu 44,1/48/96 kHz, mono/stereo dan OGG. Dengarkan batas dengan headphone.
- Crossfade: durasi 1/5/12 detik; pause/resume di tengah fade; skip/previous/seek dekat
  akhir; edit lagu berikutnya, ubah mode/repeat saat jadwal sudah disiapkan.
- Ulangi dengan DSP aktif/bypass, layar terkunci, aplikasi background, headset dan
  Bluetooth, telepon masuk, cabut headset. Tidak ada janji bebas jeda pada rute berubah.
- Preset: simpan/pilih/duplikasi/hapus lalu buka ulang. Uji meter sebelum/sesudah,
  reset klip, loudness 0/100% dengan volume sistem rendah/tinggi; bandingkan bypass.
- VoiceOver untuk lirik/antrean/slider band dan Reduce Motion pada layar baru.

Jika menemukan masalah, catat format/sample rate kedua lagu, mode/durasi, posisi,
aksi pemicu, DSP/bypass, rute audio, foreground/background, model iPhone dan iOS.
