import SwiftUI

private let dashboardBackground = Color(red: 0.045, green: 0.055, blue: 0.066)
let surface = Color(red: 0.087, green: 0.098, blue: 0.112)
let panelBorder = Color(red: 0.17, green: 0.19, blue: 0.21)
let muted = Color(red: 0.66, green: 0.71, blue: 0.75)
let accent = Color(red: 0.78, green: 0.94, blue: 0.44)
let demoColor = Color(red: 1.0, green: 0.77, blue: 0.43)
let german = Locale(identifier: "de_DE")

@MainActor
struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsAdapters = false

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 780 && !typeSize.isAccessibilitySize
            let columns = typeSize.isAccessibilitySize ? 1 : (geometry.size.width >= 940 ? 5 : 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header(wide: wide)
                    if let message = model.message, !showsAdapters {
                        Label(message, systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.phase != .live && model.phase != .demo,
                       model.lastVehicleReply != nil || model.isLastReading(.supply) {
                        Label("Zuletzt gelesene Messwerte", systemImage: "clock")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(demoColor)
                    }
                    navigation
                    switch model.page {
                    case .overview:
                        overview(wide: wide, width: geometry.size.width, columns: columns)
                    case .energy:
                        EnergyDetailView(model: model, columns: wide ? 3 : columns)
                    case .drive:
                        DriveDetailView(model: model, columns: wide ? 3 : columns)
                    case .report:
                        ReportView(model: model)
                    }
                    if let time = model.lastVehicleReply {
                        Label("Letzte Fahrzeugantwort \(time.formatted(.dateTime.hour().minute().second().locale(german)))", systemImage: "clock")
                            .font(.caption).foregroundStyle(muted)
                    }
                }
                .frame(maxWidth: 1050, alignment: .leading)
                .padding(.horizontal, wide ? 32 : 18)
                .padding(.top, wide ? 32 : 18)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(model.page)
        }
        .foregroundStyle(.white)
        .background(dashboardBackground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsAdapters, onDismiss: model.closePicker) {
            adapterPicker
        }
    }

    private var navigation: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { pageButtons }
            VStack(alignment: .leading, spacing: 6) { pageButtons }
        }
        .accessibilityLabel("Seiten")
    }

    @ViewBuilder private var pageButtons: some View {
        ForEach(DashboardModel.Page.allCases, id: \.self) { page in
            Button(page.tab) { model.page = page }
                .buttonStyle(DashboardButton(primary: page == model.page))
                .accessibilityAddTraits(page == model.page ? .isSelected : [])
        }
    }

    @ViewBuilder private func overview(wide: Bool, width: CGFloat, columns: Int) -> some View {
        if wide {
            HStack(alignment: .top, spacing: 14) {
                chargeCard.frame(width: min(335, width * 0.36))
                powerCard
            }
        } else {
            VStack(spacing: 12) {
                chargeCard
                powerCard
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            Text("Batterie und Bordnetz").font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                metricCard(.health, "Akkugesundheit", "heart.text.clipboard", "%", digits: 1)
                metricCard(.voltage, "Akkuspannung", "bolt", "V", digits: 0)
                metricCard(.current, "Akkustrom", "waveform.path", "A", digits: 1)
                metricCard(.coolant, "Akku-Kühlmittel", "thermometer.medium", "°C", digits: 1)
                metricCard(.supply, "Spannung am OBD-Port", "powerplug", "V", digits: 1)
            }
        }
    }

    private func header(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.path")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                Text("Polarwerte").font(.headline.weight(.semibold))
                Spacer(minLength: 4)
                if !typeSize.isAccessibilitySize { connectionBadge }
            }
            if wide {
                HStack(alignment: .bottom) {
                    title
                    Spacer(minLength: 16)
                    actions
                }
            } else {
                VStack(alignment: .leading, spacing: 15) {
                    title
                    if typeSize.isAccessibilitySize { connectionBadge }
                    actions
                }
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("POLESTAR 2")
                .font(.caption.weight(.semibold).monospaced()).tracking(2.2)
                .foregroundStyle(accent)
            Text(model.page.heading)
                .font(.largeTitle.weight(.semibold)).tracking(-1.3)
                .accessibilityAddTraits(.isHeader)
            if model.phase == .demo {
                Text("Simulierte Messwerte").font(.subheadline).foregroundStyle(demoColor)
            } else if let adapter = model.adapterName {
                Text(adapter).font(.subheadline).foregroundStyle(muted)
            }
        }
    }

    private var connectionBadge: some View {
        let label: String
        let color: Color
        switch model.phase {
        case .idle: (label, color) = ("Nicht verbunden", muted)
        case .scanning: (label, color) = ("Bluetooth-Suche", muted)
        case .connecting: (label, color) = ("Verbindet …", muted)
        case .adapter: (label, color) = ("Adapter verbunden", demoColor)
        case .live: (label, color) = ("Fahrzeug verbunden", accent)
        case .demo: (label, color) = ("Demo", demoColor)
        }
        return HStack(spacing: 7) {
            Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(label).font(.caption.weight(.medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(color.opacity(0.09), in: Capsule())
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { actionButtons }
            VStack(alignment: .leading, spacing: 8) { actionButtons }
        }
    }

    @ViewBuilder private var actionButtons: some View {
        switch model.phase {
        case .idle, .scanning, .demo:
            Button {
                showsAdapters = true
                model.findAdapters()
            } label: {
                Label("Adapter verbinden", systemImage: "antenna.radiowaves.left.and.right")
            }
            .buttonStyle(DashboardButton(primary: true))
            Button(model.phase == .demo ? "Demo beenden" : "Demo ansehen") {
                if model.phase == .demo { model.stop() } else { model.startDemo() }
            }
            .buttonStyle(DashboardButton(primary: false))
        case .connecting, .adapter, .live:
            Button(model.phase == .connecting ? "Abbrechen" : "Verbindung trennen") { model.stop() }
                .buttonStyle(DashboardButton(primary: false))
        }
    }

    private var chargeCard: some View {
        let charge = model.readings[.charge]?.value
        let displayCharge = model.readings[.displayCharge]?.value
        let displayText = displayCharge.map { number($0, digits: 1) + " %" } ?? "—"
        let spokenCharge = charge.map { number($0, digits: 1) + " Prozent" } ?? "Nicht verfügbar"
        let spokenDisplayCharge = displayCharge.map { number($0, digits: 1) + " Prozent" } ?? "Nicht verfügbar"
        return VStack(alignment: .leading, spacing: 13) {
            Label("Ladezustand", systemImage: "battery.75percent")
                .font(.headline).symbolRenderingMode(.monochrome)
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(panelBorder, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(135))
                if let charge, charge > 0 {
                    Circle().trim(from: 0, to: charge / 100 * 0.75)
                        .stroke(accent, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                        .rotationEffect(.degrees(135))
                }
                VStack(spacing: 1) {
                    Text(number(charge, digits: 1))
                        .font(.largeTitle.weight(.semibold)).monospacedDigit()
                        .minimumScaleFactor(0.55).lineLimit(1)
                    Text("%").font(.subheadline).foregroundStyle(muted)
                }
                .padding(.horizontal, 17)
            }
            .frame(width: 139, height: 139)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("HV-Akku · BMS")
                if model.phase == .live && model.isLastReading(.charge) { lastReadingLabel }
                Text("Fahrerdisplay · \(displayText)")
                    .monospacedDigit()
                if model.phase == .live && model.isLastReading(.displayCharge) { lastReadingLabel }
            }
            .font(.caption).foregroundStyle(muted)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 208, alignment: .topLeading)
        .panel()
        .accessibilityElement(children: .combine)
        .accessibilityValue("BMS \(spokenCharge), Fahrerdisplay \(spokenDisplayCharge)")
    }

    private var powerCard: some View {
        let isLastReading = model.isLastReading(.power)
        let lastPoint = isLastReading ? model.powerHistory.last?.time : nil
        return VStack(alignment: .leading, spacing: 9) {
            Label("Akkuleistung", systemImage: "waveform.path")
                .font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number(model.readings[.power]?.value, digits: 1))
                    .font(.largeTitle.weight(.semibold)).monospacedDigit()
                Text("kW").font(.subheadline).foregroundStyle(muted)
            }
            if model.phase == .live && isLastReading { lastReadingLabel }
            PowerChart(points: model.powerHistory, lastPoint: lastPoint)
                .frame(height: 92)
            HStack {
                Text("−60 s")
                Spacer()
                Text(lastPoint == nil ? "Jetzt" : "Letzter Messpunkt")
            }
            .font(.caption2.monospaced()).foregroundStyle(muted)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 208, alignment: .topLeading)
        .panel()
    }

    private func metricCard(_ metric: Metric, _ title: String, _ symbol: String, _ unit: String, digits: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.subheadline).foregroundStyle(accent)
                .accessibilityHidden(true)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number(model.readings[metric]?.value, digits: digits))
                    .font(.title3.weight(.semibold)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(muted)
            }
            if model.phase == .live && model.isLastReading(metric) { lastReadingLabel }
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .panel(padding: 13)
        .accessibilityElement(children: .combine)
    }

    private var adapterPicker: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Bluetooth-Adapter").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("Schließen", systemImage: "xmark") { showsAdapters = false }
                    .labelStyle(.iconOnly)
                    .buttonStyle(DashboardButton(primary: false))
            }
            Text("Stecke den OBD2-Adapter ein und schalte den Polestar ein. Wähle den Adapter in der Liste aus.")
                .font(.subheadline).foregroundStyle(muted)
            if model.phase == .scanning {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(accent)
                    Text("Suche nach BLE-Adaptern …").font(.subheadline)
                }
            }
            if let message = model.message {
                Text(message).font(.subheadline).foregroundStyle(demoColor)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.adapters) { adapter in
                        Button {
                            model.connect(to: adapter)
                            showsAdapters = false
                        } label: {
                            HStack {
                                Label(adapter.name, systemImage: "antenna.radiowaves.left.and.right")
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(muted).accessibilityHidden(true)
                            }
                            .panel(padding: 13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if model.phase != .scanning {
                Button("Erneut suchen", systemImage: "arrow.clockwise") { model.findAdapters() }
                    .buttonStyle(DashboardButton(primary: true))
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #if os(macOS)
        .frame(width: 460, height: 370)
        #endif
        .foregroundStyle(.white)
        .background(dashboardBackground)
        .preferredColorScheme(.dark)
    }
}

private struct PowerChart: View {
    let points: [Sample]
    let lastPoint: Date?

    var body: some View {
        let end = lastPoint ?? Date()
        let recent = points.filter { end.timeIntervalSince($0.time) <= 60 }
        ZStack {
            Canvas { context, size in
                for step in 0...3 {
                    let y = size.height * CGFloat(step) / 3
                    let line = Path { path in
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(line, with: .color(panelBorder), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                }
                guard recent.count > 1, let minimum = recent.map(\.value).min(),
                      let maximum = recent.map(\.value).max() else { return }
                let low = min(0, minimum) - 0.5
                let high = max(0, maximum) + 0.5
                var previous: Date?
                let path = Path { path in
                    for sample in recent {
                        let x = size.width * (1 + sample.time.timeIntervalSince(end) / 60)
                        let y = size.height * (1 - (sample.value - low) / (high - low))
                        let point = CGPoint(x: x, y: y)
                        if let previous, sample.time.timeIntervalSince(previous) < 12 {
                            path.addLine(to: point)
                        } else {
                            path.move(to: point)
                        }
                        previous = sample.time
                    }
                }
                context.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if recent.count < 2 {
                Text("Noch kein Leistungsverlauf")
                    .font(.caption).foregroundStyle(muted)
                    .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recent.count < 2 ? "Noch kein Leistungsverlauf" : "Leistungsverlauf der letzten 60 Sekunden")
    }
}

var lastReadingLabel: some View {
    Text("Zuletzt gelesen").font(.caption2).foregroundStyle(demoColor)
}

struct DashboardButton: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 13).padding(.vertical, 10)
            .frame(minHeight: 44)
            .foregroundStyle(primary ? dashboardBackground : .white)
            .background(primary ? accent : surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(primary ? .clear : panelBorder) }
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

extension View {
    func panel(padding: CGFloat = 17) -> some View {
        self.padding(padding)
            .background(surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(panelBorder).allowsHitTesting(false) }
    }
}

func number(_ value: Double?, digits: Int) -> String {
    value?.formatted(.number.precision(.fractionLength(digits)).locale(german)) ?? "—"
}

private extension DashboardModel.Page {
    var tab: String {
        switch self {
        case .overview: "Übersicht"
        case .energy: "Akku & Laden"
        case .drive: "Antrieb & Fahrt"
        case .report: "Bericht"
        }
    }

    var heading: String {
        switch self {
        case .overview: "Fahrzeugdaten"
        case .energy: "HV-Akku, Laden & 12 V"
        case .drive: "Antrieb & Fahrt"
        case .report: "Fahrzeugbericht"
        }
    }
}
