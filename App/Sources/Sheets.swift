import SwiftUI

// MARK: - DSP sheet

struct DSPSheet: View {
    @ObservedObject var eq: EQStore
    @EnvironmentObject private var player: PlaybackController
    @Environment(\.dismiss) private var dismiss
    @State private var namingPreset = false
    @State private var presetName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                EQCurveView(gains: eq.settings.gains) { index, gain in
                    eq.settings.setGain(gain, at: index)
                }
                .frame(height: 132)
                .padding(.horizontal, AM.gutter)

                presets
                bands
                headroom
                effects
                playback
                footer
            }
            .padding(.top, 6)
            .padding(.bottom, 34)
        }
        .scrollIndicators(.hidden)
        .background(AM.bg.opacity(0.35))
        .alert("Simpan Preset", isPresented: $namingPreset) {
            TextField("Nama preset", text: $presetName)
            Button("Batal", role: .cancel) { presetName = "" }
            Button("Simpan") { eq.savePreset(name: presetName); presetName = "" }
                .disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Preset menyimpan pengaturan equalizer dan efek saat ini.")
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Equalizer & Efek")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                Text("10-band · bass · reverb")
                    .font(Typo.caption)
                    .foregroundStyle(AM.tertiary)
            }
            Spacer()
            Toggle("", isOn: $eq.settings.isEnabled)
                .labelsHidden()
                .tint(AM.red)
                .accessibilityLabel("Equalizer dan bass boost")
            Button {
                Haptics.tick()
                dismiss()
            } label: {
                Text("Selesai")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.12), in: Capsule(style: .continuous))
            }
            .buttonStyle(.tactile)
        }
        .padding(.horizontal, AM.gutter)
    }

    private var presets: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(EQPreset.allCases) { preset in
                    let selected = eq.settings.preset == preset
                    Button {
                        Haptics.impact(.light)
                        withAnimation(reduceMotion ? nil : Motion.bouncy) {
                            eq.settings.apply(preset)
                        }
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.75))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? AM.red : Color.white.opacity(0.08))
                            )
                    }
                    .buttonStyle(.cardPress)
                }
                ForEach(eq.savedPresets) { preset in
                    Button(preset.name) { eq.settings = preset.settings }
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .contextMenu {
                            Button("Duplikasi") { eq.duplicatePreset(preset) }
                            Button("Hapus", role: .destructive) { eq.deletePreset(preset) }
                        }
                }
                Button { namingPreset = true } label: {
                    Label("Simpan", systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
            }
            .padding(.horizontal, AM.gutter)
        }
        .scrollIndicators(.hidden)
    }

    private var bands: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(EQSettings.frequencies.indices), id: \.self) { index in
                    BandSlider(
                        gain: eq.settings.gains[index],
                        label: EQSettings.label(for: EQSettings.frequencies[index]),
                        delay: Double(index) * 0.028
                    ) { value in
                        eq.settings.setGain(value, at: index)
                    }
                }
            }
            .frame(height: 168)
            .padding(.horizontal, 10)

            HStack(spacing: 0) {
                ForEach(Array(EQSettings.frequencies.indices), id: \.self) { index in
                    Text(EQSettings.label(for: EQSettings.frequencies[index]))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(AM.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 10)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .glassCard(radius: 18, opacity: 0.04)
        .padding(.horizontal, AM.gutter)
    }

    private var effects: some View {
        VStack(alignment: .leading, spacing: 18) {
            Toggle("Bypass efek", isOn: $eq.settings.bypassEffects)
                .tint(AM.red)
                .accessibilityHint("Menonaktifkan EQ, bass, loudness, reverb, delay, dan preamp. Limiter keselamatan tetap aktif.")
            Text("Bypass melewati EQ, bass, loudness, reverb, delay dan preamp; limiter keselamatan tetap aktif.")
                .font(Typo.caption)
                .foregroundStyle(AM.tertiary)

            EffectSlider(
                title: "Loudness",
                subtitle: "Kompensasi bass dan treble untuk volume rendah",
                value: $eq.settings.loudness,
                range: 0...100,
                unit: "%",
                tint: AM.red
            )

            EffectSlider(
                title: "Bass Boost",
                subtitle: "Low shelf 80 Hz · limiter otomatis",
                value: $eq.settings.bassBoost,
                range: 0...12,
                unit: "dB",
                tint: AM.red
            )

            EffectSlider(
                title: "Preamp",
                subtitle: "Gain sebelum EQ · headroom boost ditambahkan otomatis",
                value: $eq.settings.preamp,
                range: -12...0,
                unit: "dB",
                tint: .white
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Reverb")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(Int(eq.settings.reverbMix))%")
                        .font(Typo.time)
                        .foregroundStyle(AM.secondary)
                }
                HStack(spacing: 8) {
                    ForEach(ReverbRoom.allCases) { room in
                        let selected = eq.settings.reverbRoom == room
                        Button {
                            Haptics.tick()
                            eq.settings.reverbRoom = room
                        } label: {
                            Text(room.label)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.7))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(selected ? Color.white.opacity(0.18) : Color.white.opacity(0.06))
                                )
                        }
                        .buttonStyle(.cardPress)
                    }
                }
                Slider(value: $eq.settings.reverbMix, in: 0...100)
                    .tint(AM.red)
            }

            EffectSlider(
                title: "Delay",
                subtitle: "Pantulan stereo 120 ms",
                value: $eq.settings.delayMix,
                range: 0...30,
                unit: "%",
                tint: .white
            )
        }
        .padding(16)
        .glassCard(radius: 18, opacity: 0.04)
        .padding(.horizontal, AM.gutter)
    }

    private var headroom: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let levels = player.engine.readLevels()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Headroom · sample peak").font(.headline)
                    Spacer()
                    Button("Reset klip") { player.engine.resetClipping() }
                        .font(.caption)
                }
                levelRow("Sebelum DSP", reading: levels.pre)
                levelRow("Sesudah DSP", reading: levels.post)
                Text("Sesudah DSP diukur setelah limiter dan volume aplikasi. Klip menunjukkan sampel mencapai 0 dBFS, bukan true peak.")
                    .font(Typo.caption).foregroundStyle(AM.tertiary)
            }
            .padding(16)
            .glassCard(radius: 18, opacity: 0.04)
            .padding(.horizontal, AM.gutter)
        }
    }

    private var playback: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Transisi Pemutaran").font(.headline)
            Picker("Mode transisi", selection: $player.transition.mode) {
                ForEach(TransitionMode.allCases) { mode in Text(mode.label).tag(mode) }
            }
            .pickerStyle(.segmented)
            if player.transition.mode == .crossfade {
                HStack {
                    Text("Durasi crossfade")
                    Spacer()
                    Text("\(Int(player.transition.boundedSeconds)) detik").monospacedDigit()
                }.font(.subheadline)
                Slider(value: $player.transition.seconds, in: 1...12, step: 1)
                    .tint(AM.red)
                    .accessibilityLabel("Durasi crossfade dalam detik")
            }
            Text("Gapless menjadwalkan batas asli; crossfade menumpuk dua lagu. Lagu pendek memakai overlap lebih singkat. Bila preload terlambat atau file rusak, pergantian kembali normal atau berhenti dengan pesan. Keheningan bawaan file tidak dipotong; padding MP3/AAC dan perubahan rute dapat menyisakan jeda.")
                .font(Typo.caption).foregroundStyle(AM.secondary)
        }
        .padding(16)
        .glassCard(radius: 18, opacity: 0.04)
        .padding(.horizontal, AM.gutter)
    }

    private func levelRow(_ title: String, reading: AudioLevelMeter.Reading) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(String(format: "%.1f dBFS", reading.decibels)).monospacedDigit()
            if reading.clipped { Text("KLIP").foregroundStyle(AM.red) }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    Haptics.impact(.medium)
                    withAnimation(reduceMotion ? nil : Motion.bouncy) { eq.settings.reset() }
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.10), in: Capsule(style: .continuous))
                }
                .buttonStyle(.tactile)

                Text(eq.settings.isEnabled ? "Aktif" : "Nonaktif")
                    .font(Typo.caption)
                    .foregroundStyle(AM.tertiary)
            }

            Text("Music Tape v\(AppInfo.version)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AM.quaternary)
        }
        .padding(.horizontal, AM.gutter)
    }
}

// MARK: - Band slider

struct BandSlider: View {
    var gain: Double
    var label: String
    var delay: Double
    var onChange: (Double) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var gainLabel: String {
        let rounded = (gain * 10).rounded() / 10
        return rounded > 0 ? "+\(String(format: "%.1f", rounded))" : String(format: "%.1f", rounded)
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(gainLabel)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(abs(gain) < 0.05 ? AM.quaternary : AM.secondary)
                .frame(height: 10)

            GeometryReader { proxy in
                let height = proxy.size.height
                let usable = max(1, height / 2 - 11)
                let offset = -CGFloat(gain / 12) * usable

                ZStack {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 4)
                    Rectangle()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 10, height: 0.5)

                    Capsule()
                        .fill(AM.red.opacity(0.85))
                        .frame(width: 4, height: abs(offset))
                        .offset(y: offset / 2)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 17, height: 17)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .offset(y: offset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let fraction = 1 - (value.location.y / height)
                            let raw = Double(fraction) * 24 - 12
                            onChange(max(-12, min(12, raw)))
                        }
                )
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : Motion.bouncy.delay(delay), value: gain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Equalizer \(label) hertz")
        .accessibilityValue("\(gainLabel) desibel")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(12, gain + 0.5))
            case .decrement: onChange(max(-12, gain - 0.5))
            @unknown default: break
            }
        }
    }
}

// MARK: - EQ curve

struct EQCurveView: View {
    var gains: [Double]
    var onEdit: (Int, Double) -> Void

    @State private var activeIndex: Int?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let inset: CGFloat = 10
            let points = curvePoints(
                size: CGSize(width: width - inset * 2, height: height - inset * 2),
                inset: inset
            )
            let line = smoothPath(points)

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)

                grid(height: height)

                fillPath(line: line, points: points, height: height)
                    .fill(
                        LinearGradient(
                            colors: [AM.red.opacity(0.42), AM.red.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                line
                    .stroke(
                        LinearGradient(colors: [Color.white.opacity(0.9), AM.red], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: AM.red.opacity(0.55), radius: 8)

                ForEach(Array(points.indices), id: \.self) { index in
                    Circle()
                        .fill(activeIndex == index ? Color.white : Color.white.opacity(0.7))
                        .frame(width: activeIndex == index ? 9 : 6, height: activeIndex == index ? 9 : 6)
                        .position(points[index])
                        .animation(Motion.snappy, value: activeIndex)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let count = gains.count
                        guard count > 1 else { return }
                        let usable = max(1, width - inset * 2)
                        let relative = min(1, max(0, (value.location.x - inset) / usable))
                        let index = Int((relative * CGFloat(count - 1)).rounded())
                        let fraction = 1 - (value.location.y / height)
                        let gain = Double(fraction) * 2 * 12 - 12
                        if activeIndex != index {
                            activeIndex = index
                            Haptics.tick()
                        }
                        onEdit(index, max(-12, min(12, gain)))
                    }
                    .onEnded { _ in activeIndex = nil }
            )
        }
    }

    private func curvePoints(size: CGSize, inset: CGFloat) -> [CGPoint] {
        guard !gains.isEmpty else { return [] }
        return gains.enumerated().map { index, gain in
            let x = inset + CGFloat(index) / CGFloat(max(1, gains.count - 1)) * size.width
            let normalized = CGFloat(max(-12, min(12, gain)) / 12)
            let y = inset + size.height / 2 - normalized * (size.height / 2) * 0.9
            return CGPoint(x: x, y: y)
        }
    }

    private func grid(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { index in
                Rectangle()
                    .fill(Color.white.opacity(index == 2 ? 0.10 : 0.05))
                    .frame(height: index == 2 ? 1 : 0.5)
                if index < 4 { Spacer() }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .allowsHitTesting(false)
    }

    private func fillPath(line: Path, points: [CGPoint], height: CGFloat) -> Path {
        var filled = line
        guard let first = points.first, let last = points.last else { return filled }
        filled.addLine(to: CGPoint(x: last.x, y: height))
        filled.addLine(to: CGPoint(x: first.x, y: height))
        filled.closeSubpath()
        return filled
    }

    private func smoothPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for index in 0..<(points.count - 1) {
            let p0 = points[max(0, index - 1)]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = points[min(points.count - 1, index + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

// MARK: - Effect slider

struct EffectSlider: View {
    var title: String
    var subtitle: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var unit: String
    var tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(AM.tertiary)
                }
                Spacer()
                Text(String(format: "%.0f %@", value, unit))
                    .font(Typo.time)
                    .foregroundStyle(AM.secondary)
            }
            Slider(value: $value, in: range)
                .tint(tint)
                .accessibilityLabel(title)
        }
    }
}

// MARK: - Queue

struct QueueSheet: View {
    @EnvironmentObject private var player: PlaybackController
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Antrean")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(player.queue.count) lagu")
                        .font(Typo.caption)
                        .foregroundStyle(AM.tertiary)
                }
                Spacer()
                Button {
                    player.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(player.shuffle ? AM.red : .white)
                        .frame(width: 38, height: 38)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile)
                .accessibilityLabel(player.shuffle ? "Matikan acak" : "Acak lagu berikutnya")
                Button(editMode == .active ? "Selesai" : "Ubah") {
                    editMode = editMode == .active ? .inactive : .active
                }
                .font(.subheadline)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile)
                .accessibilityLabel("Tutup antrean")
            }
            .padding(.horizontal, AM.gutter)
            .padding(.top, 18)
            .padding(.bottom, 10)

            List {
                if let current = player.current {
                    Section("Sedang Diputar") {
                        queueRow(current, isCurrent: true)
                    }
                }
                Section {
                    let start = min(player.index + 1, player.queue.count)
                    let upcoming = Array(player.queue.dropFirst(start))
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { offset, track in
                        Button {
                            player.jump(to: start + offset)
                            Haptics.impact(.light)
                        } label: {
                            queueRow(track, isCurrent: false)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { player.removeUpcoming(at: $0) }
                    .onMove { player.moveUpcoming(from: $0, to: $1) }
                    if upcoming.isEmpty {
                        Text("Tidak ada lagu berikutnya.").foregroundStyle(AM.secondary)
                    }
                } header: {
                    HStack {
                        Text("Berikutnya")
                        Spacer()
                        Button("Bersihkan") { player.clearUpcoming() }
                            .disabled(player.index + 1 >= player.queue.count)
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .scrollContentBackground(.hidden)
        }
    }

    private func queueRow(_ track: Track, isCurrent: Bool) -> some View {
        HStack(spacing: 12) {
            ArtworkView(key: track.artworkKey, palette: track.palette, corner: 5)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(Typo.rowTitle).foregroundStyle(isCurrent ? AM.red : .white).lineLimit(1)
                Text(track.artist).font(Typo.caption).foregroundStyle(AM.secondary).lineLimit(1)
            }
            Spacer()
            if isCurrent { NowPlayingBars(isPlaying: player.isPlaying) }
            Text(track.durationLabel).font(Typo.time).foregroundStyle(AM.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

// MARK: - Track info / lyrics

struct TrackInfoSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController
    @Environment(\.dismiss) private var dismiss
    var track: Track
    @State private var showLyrics = false

    private var lyrics: [(time: String, text: String)] {
        guard let url = library.resolveURL(for: track) else { return [] }
        let lrc = url.deletingPathExtension().appendingPathExtension("lrc")
        guard let contents = try? String(contentsOf: lrc, encoding: .utf8) else { return [] }
        return contents
            .split(separator: "\n")
            .compactMap { line -> (String, String)? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") else { return nil }
                let stamp = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
                let text = String(trimmed[trimmed.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, stamp.contains(":") else { return nil }
                let parts = stamp.split(separator: ":")
                guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]) else { return nil }
                return (Track.timeLabel(Double(minutes) * 60 + seconds), text)
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    ArtworkView(key: track.artworkKey, palette: track.palette, corner: 10)
                        .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                        Text(track.artist)
                            .font(Typo.subheadline)
                            .foregroundStyle(AM.secondary)
                        Text(track.album)
                            .font(Typo.caption)
                            .foregroundStyle(AM.tertiary)
                        HStack(spacing: 6) {
                            QualityBadge(track: track)
                            Text(track.resolutionLabel)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(AM.tertiary)
                        }
                        .padding(.top, 2)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Button {
                        library.toggleFavorite(track)
                        Haptics.success()
                    } label: {
                        Label(track.favorite ? "Disukai" : "Sukai", systemImage: track.favorite ? "heart.fill" : "heart")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(track.favorite ? AM.red : .white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.09), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.tactile)
                    .symbolEffect(.bounce, value: library.track(id: track.id)?.favorite ?? track.favorite)
                    Button {
                        dismiss()
                    } label: {
                        Label("Tutup", systemImage: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.09), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.tactile)
                    Spacer()
                }

                Button {
                    showLyrics = true
                } label: {
                    Label("Buka Lirik", systemImage: "quote.bubble")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }

                if !lyrics.isEmpty {
                    Text("LIRIK")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(AM.tertiary)
                        .padding(.top, 6)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(lyrics.indices), id: \.self) { index in
                            HStack(alignment: .top, spacing: 10) {
                                Text(lyrics[index].time)
                                    .font(Typo.time)
                                    .foregroundStyle(AM.quaternary)
                                    .frame(width: 40, alignment: .leading)
                                Text(lyrics[index].text)
                                    .font(.system(size: 15))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                }

                Text("DETAIL FILE")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AM.tertiary)
                    .padding(.top, 6)

                VStack(spacing: 0) {
                    infoRow("Kontainer", track.container.uppercased())
                    infoRow("Sample rate", String(format: "%.1f kHz", track.sampleRate / 1000))
                    infoRow("Bit depth", track.bitDepth.map { "\($0)-bit" } ?? "—")
                    infoRow("Channel", track.channelCount == 1 ? "Mono" : "Stereo")
                    infoRow("Durasi", track.durationLabel)
                    infoRow("Genre", track.genre ?? "—")
                    infoRow("File", track.fileName)
                }
            }
            .padding(AM.gutter)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .fullScreenCover(isPresented: $showLyrics) {
            LyricsView(track: track)
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(Typo.caption)
                .foregroundStyle(AM.tertiary)
            Spacer(minLength: 12)
            Text(value)
                .font(Typo.caption)
                .foregroundStyle(.white.opacity(0.86))
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AM.hairline).frame(height: 0.5)
        }
    }
}
