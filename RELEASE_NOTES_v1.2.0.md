# Music Tape v1.2.0 · build 3

Unsigned IPA untuk sideload, iOS 17+, arm64. Bundle ID `dev.zakif.musictape`.

## Baru
- Lirik offline `.lrc` / `.txt`: impor per lagu, layar penuh, sorotan otomatis,
  tap baris untuk seek, offset ±30 detik yang disimpan per lagu.
- Antrean: putar berikutnya, tambah, drag urutan, swipe hapus, bersihkan berikutnya,
  shuffle hanya lagu berikutnya, repeat, pemulihan antrean/lagu/posisi dalam keadaan jeda.
- Mode Normal, Gapless, atau Crossfade 1–12 detik di panel EQ/DSP. Dua deck
  menyiapkan lagu berikutnya sebelum batas; kedua jalur melewati DSP yang sama.
- Preset DSP sendiri: simpan, pilih, duplikasi, hapus; kompatibel pengaturan v1.1.
- Meter sample-peak sebelum/sesudah DSP dan indikator klip yang bisa direset.
- Loudness opsional mengikuti volume aplikasi × sistem; headroom boost otomatis,
  perubahan gain bertahap, bypass EQ/bass/loudness/reverb/delay/preamp.
  Limiter keselamatan, volume, metering, dan transisi tidak ikut dibypass.

Efek baru dan crossfade tidak aktif secara bawaan. Data musik/playlist lama dipertahankan.

## Verifikasi dan batasan
Publikasi mensyaratkan tujuh suite tes Swift macOS, kompilasi Release iOS,
dan pemeriksaan integritas IPA/bundle ID/versi/executable arm64. `tests.log`,
`xcodebuild.log`, serta checksum SHA-256 disertakan sebagai bukti.

Tes render offline memeriksa PCM dari dua deck native CAF termasuk batas terjadwal,
pause, seek, dan clear; bukan bukti playback di iPhone atau seluruh format.
Crossfade memakai ramp gain linear yang diperbarui timer, bukan automasi sample-accurate.
Kestabilan saat beban UI tinggi/background/Bluetooth dan transisi beda sample rate
masih perlu diuji di iPhone. Lihat `TESTING.md`.

Gapless tidak menghapus keheningan bawaan file atau menjamin pemotongan padding
encoder MP3/AAC. Preload terlambat, seek sangat dekat akhir, atau perubahan rute
dapat kembali ke pergantian normal. Lagu sangat pendek membatasi overlap hingga
separuh durasi masing-masing. File berikutnya yang hilang/rusak menampilkan pesan,
bukan diam-diam dilewati. Opus tetap tidak didukung decoder Vorbis.
Meter bukan true-peak; loudness bukan pengukuran SPL headphone.

Pengujian dengar dan interaksi di iPhone dilakukan pengguna setelah sideload;
build ini tidak diklaim sudah lulus pengujian perangkat.
