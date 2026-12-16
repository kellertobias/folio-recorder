import SwiftUI

extension Color {
  static let base = Color(red: 0.067, green: 0.078, blue: 0.087)
  static let pane = Color(red: 0.098, green: 0.113, blue: 0.122)
  static let inset = Color(red: 0.048, green: 0.058, blue: 0.066)
  static let sea = Color(red: 0.42, green: 0.86, blue: 0.74)
  static let coral = Color(red: 1, green: 0.40, blue: 0.35)
  static let honey = Color(red: 1, green: 0.77, blue: 0.40)
  static let soft = Color(white: 0.66)
  static let line = Color.white.opacity(0.095)
}
extension View {
  func panel(_ color: Color = .pane) -> some View {
    self.background(color, in: RoundedRectangle(cornerRadius: 12)).overlay(
      RoundedRectangle(cornerRadius: 12).stroke(Color.line))
  }
  func eyebrow() -> some View {
    self.font(.system(size: 10, weight: .bold)).tracking(1.3).foregroundStyle(Color.soft)
  }
}
struct LevelBar: View {
  @ObservedObject var s: Studio
  var body: some View {
    let db = 20 * log10(max(s.level, 0.0001))
    VStack(spacing: 4) {
      HStack(spacing: 6) {
        Text("INPUT").eyebrow()
        Spacer()
        if s.clipHold {
          Button("CLIP") { s.clipHold = false }.foregroundStyle(Color.coral).buttonStyle(.plain)
        }
        Text(db < -70 ? "−∞ dBFS" : String(format: "%.1f dBFS", db)).monospacedDigit()
          .foregroundStyle(Color.soft)
      }.font(.caption)
      Canvas { ctx, size in
        for i in 0..<54 {
          let x = CGFloat(i) * size.width / 54
          let color: Color = i > 50 ? .coral : i > 43 ? .honey : .sea
          let bar = CGRect(x: x, y: 0, width: max(1, size.width / 54 - 1.6), height: size.height)
          ctx.fill(
            Path(roundedRect: bar, cornerRadius: 1),
            with: .color(Float(i) - 54 < db ? color : color.opacity(0.16)))
        }
      }.frame(height: 10)
      HStack {
        ForEach(["−54", "−42", "−30", "−18", "−6", "0"], id: \.self) { n in
          if n != "−54" { Spacer() }
          Text(n)
        }
      }.font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.soft)
    }
  }
}
struct Timeline: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Label("Original", systemImage: "waveform").foregroundStyle(Color.sea)
        Label("Cut", systemImage: "scissors").foregroundStyle(Color.coral)
        Label("Marker", systemImage: "bookmark.fill").foregroundStyle(Color.honey)
        if s.quiet.enabled {
          Label("Silence", systemImage: "waveform.slash").foregroundStyle(Color.cyan)
        }
        Spacer()
        Text("⌥ drag to cut noise").foregroundStyle(Color.soft)
        Image(systemName: "magnifyingglass").foregroundStyle(Color.soft)
        Picker(
          "Range",
          selection: Binding(
            get: { s.zoom },
            set: { zoom in
              s.zoom = zoom
              s.offset = max(0, min(s.duration - s.width, s.cursor - s.width / 2))
            })
        ) {
          ForEach([2, 5, 15, 30, 60, 180, 600, 0], id: \.self) { n in
            Text(n == 0 ? "Fit" : n >= 60 ? "\(n/60) min" : "\(n) sec").tag(Double(n))
          }
        }.labelsHidden().frame(width: 95)
      }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 15).frame(height: 39)
      Divider()
      GeometryReader { geo in
        let w = geo.size.width
        let h = geo.size.height
        let scale = w / s.width
        let visible = s.session.cuts.filter {
          $0.start < s.offset + s.width && max($0.end, $0.click) >= s.offset
        }
        let rows = Array(
          visible.filter { $0.noise != true }.sorted {
            ($0.id == s.selected ? 0 : 1) < ($1.id == s.selected ? 0 : 1)
          }.prefix(3)
        )
        let base = rows.isEmpty ? h : max(88, h - CGFloat(rows.count) * 36)
        ZStack {
          Canvas { ctx, size in
            func x(_ t: Double) -> Double { (t - s.offset) * scale }
            func rect(_ a: Double, _ b: Double, _ y: Double, _ height: Double, _ color: Color) {
              guard b > a else { return }
              ctx.fill(Path(CGRect(x: a, y: y, width: b - a, height: height)), with: .color(color))
            }
            func text(_ str: String, _ px: Double, _ py: Double, _ color: Color) {
              ctx.draw(
                Text(str).font(.system(size: 10, weight: .medium, design: .monospaced))
                  .foregroundColor(color), at: CGPoint(x: px, y: py), anchor: .leading)
            }
            let step =
              [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1200, 3600].first {
                $0 * scale > 75
              } ?? 7200
            for tick in stride(
              from: floor(s.offset / step) * step, through: s.offset + s.width, by: step)
            {
              let px = x(tick)
              rect(px, px + 1, 19, h - 19, .white.opacity(0.085))
              for k in 1...4 {
                let dx = px + Double(k) * scale * step / 5
                rect(dx, dx + 1, 20, 5, .white.opacity(0.15))
              }
              let label =
                step < 1
                ? String(format: "%.1fs", tick)
                : String(stamp(tick, precise: false).suffix(tick >= 3600 ? 8 : 5))
              text(label, px + 5, 12, .soft)
            }
            rect(0, w, 25, 1, .line)
            func wave(
              _ origin: Double, _ time: Double, _ limit: Double, _ y: Double, _ amp: Double,
              _ tint: Color
            ) {
              let start = max(0, x(origin))
              let end = min(w, x(origin + max(0, limit - time)))
              guard end > start else { return }
              let bins = s.session.rate / Double(Int(s.session.rate * 0.004))
              var path = Path()
              let strideX = scale > 170 ? 2.3 : 1.55
              for px in stride(from: start, to: end, by: strideX) {
                let second = (px - x(origin)) / scale + time
                let a = max(0, Int(second * bins))
                let b = min(s.peaks.count, max(a + 1, Int((second + strideX / scale) * bins)))
                if a >= b { continue }
                let v = s.peak(a, b)
                let length = max(0.55, amp * min(1, sqrt(Double(v))))
                path.move(to: CGPoint(x: px, y: y - length))
                path.addLine(to: CGPoint(x: px, y: y + length))
              }
              ctx.stroke(path, with: .color(tint), lineWidth: strideX - 0.42)
            }
            let center = (base + 32) / 2
            rect(0, w, center, 1, .line)
            wave(0, 0, s.duration, center, max(8, (base - 50) / 2), .sea)
            for gap in s.session.gaps ?? [] {
              let a = x(Double(gap.lowerBound) / s.session.rate)
              let b = x(Double(gap.upperBound) / s.session.rate)
              if b > 0 && a < w { rect(max(0, a), min(w, b), 26, base - 26, .cyan.opacity(0.18)) }
            }
            if let a = s.rangeStart, let b = s.rangeEnd {
              rect(x(min(a, b)), x(max(a, b)), 26, base - 26, .coral.opacity(0.45))
            }
            for c in visible {
              let a = x(c.start)
              let b = x(c.end)
              let chosen = c.id == s.selected
              let tint: Color = c.enabled ? .coral : .honey
              if c.enabled || chosen {
                rect(a, b, 26, base - 26, tint.opacity(c.enabled ? 0.21 : 0.07))
                if c.enabled {
                  var stripes = Path()
                  for px in stride(from: max(0, a), to: min(w, b), by: 10.0) {
                    let len = min(15, b - px)
                    stripes.move(to: CGPoint(x: px, y: base))
                    stripes.addLine(to: CGPoint(x: px + len, y: base - len))
                  }
                  ctx.stroke(stripes, with: .color(tint.opacity(0.6)), lineWidth: 1)
                }
                for px in [a, b] {
                  rect(px - 0.7, px + 0.7, 26, base - 26, tint)
                  if chosen { rect(px - 3, px + 3, center - 11, 22, tint) }
                }
              }
              rect(x(c.click), x(c.click) + 1, 26, base - 26, .coral.opacity(0.7))
              text("×", x(c.click) + 2, base - 10, .coral)
            }
            for (i, c) in rows.enumerated() {
              let y = base + Double(i) * 36
              let a = c.start
              let b = min(s.duration, c.end + max(3, c.end - c.start))
              rect(0, w, y, 1, .line)
              let color: Color = c.enabled ? .sea : .honey
              rect(x(a), x(a + b - c.end), y + 3, 30, color.opacity(0.12))
              wave(a, c.end, b, y + 18, 13, color.opacity(0.74))
              let index = (s.session.cuts.firstIndex { $0.id == c.id } ?? 0) + 1
              rect(0, 76, y + 4, 28, .inset.opacity(0.9))
              text("TAKE " + String(format: "%02d", index), 10, y + 18, color)
            }
            for m in s.session.marks where x(m.time) >= 0 && x(m.time) < w {
              let xx = x(m.time)
              rect(xx, xx + 1, 26, h - 26, .honey)
              let str = String(m.name.prefix(23))
              rect(xx, xx + Double(str.count) * 6.1 + 10, 26, 16, .honey)
              text(str, xx + 4, 34, .inset)
            }
            let px = x(s.cursor)
            rect(px, px + 1.5, 18, h - 18, .white)
            var cap = Path()
            cap.move(to: CGPoint(x: px - 5, y: 18))
            cap.addLine(to: CGPoint(x: px + 5, y: 18))
            cap.addLine(to: CGPoint(x: px, y: 25))
            cap.closeSubpath()
            ctx.fill(cap, with: .color(.white))
          }
          if s.frames == 0 {
            VStack(spacing: 8) {
              Image(systemName: "waveform").font(.system(size: 26)).foregroundStyle(Color.sea)
              Text(s.active ? "Checking input" : "Ready for a reading").font(.headline)
              Text(
                s.active
                  ? "Watch the meter, then press Record."
                  : "Record a take or import audio to begin."
              ).foregroundStyle(Color.soft)
            }.padding(.horizontal, 22).padding(.vertical, 14).background(Color.inset)
          }
        }.background(Color.inset).clipped().contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0).onChanged { g in
              guard !s.recording else { return }
              let t = s.offset + g.startLocation.x / scale
              if s.mode == 6 || (s.mode == 0 && NSEvent.modifierFlags.contains(.option)) {
                s.mode = 6
                s.rangeStart = min(s.duration, max(0, t))
                s.rangeEnd = min(s.duration, max(0, s.offset + g.location.x / scale))
                return
              }
              if s.drag == nil && s.mode == 0 {
                if g.startLocation.y >= base {
                  let i = Int((g.startLocation.y - base) / 36)
                  if rows.indices.contains(i) {
                    s.selected = rows[i].id
                    s.seek(rows[i].start)
                  }
                  s.mode = 5
                  return
                }
                if let c = visible.sorted(by: { abs($0.start - t) < abs($1.start - t) }).first(
                  where: {
                    abs($0.start - t) * scale < 8 || abs($0.end - t) * scale < 8
                      || ($0.id == s.selected && t > $0.start && t < $0.end)
                  })
                {
                  s.drag = c
                  s.selected = c.id
                  s.mode = abs(c.start - t) * scale < 8 ? 1 : abs(c.end - t) * scale < 8 ? 2 : 3
                } else {
                  s.mode = 4
                }
              }
              if let c = s.drag, abs(g.translation.width) > 0.5 {
                let shift = g.translation.width / scale
                if s.mode == 1 { s.adjust(c.id, min(c.end - 0.01, c.start + shift), c.end) }
                if s.mode == 2 { s.adjust(c.id, c.start, c.end + shift) }
                if s.mode == 3 {
                  let d = max(-c.start, min(s.duration - c.end, shift))
                  s.adjust(c.id, c.start + d, c.end + d)
                }
              } else if s.mode == 4 {
                s.seek(s.offset + g.location.x / scale)
              }
            }.onEnded { _ in
              if s.mode == 6, let a = s.rangeStart, let b = s.rangeEnd { s.noiseRange(a, b) }
              s.rangeStart = nil
              s.rangeEnd = nil
              s.drag = nil
              s.mode = 0
              s.save()
            })
      }.frame(minHeight: 185)
      if s.duration > s.width && !s.recording {
        Slider(value: $s.offset, in: 0...max(0.001, s.duration - s.width)).controlSize(.mini)
          .padding(.horizontal, 12).disabled(s.recording)
      }
    }.panel().clipShape(RoundedRectangle(cornerRadius: 12))
  }
}
