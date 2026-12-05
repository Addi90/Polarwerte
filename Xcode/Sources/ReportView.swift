import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ReportView: View {
    @ObservedObject var model: DashboardModel
    @State private var document: ReportDocument?
    @State private var filename = "Polarwerte-Bericht"
    @State private var showsExport = false
    @State private var exportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Der Bericht umfasst Hochvoltakku, Laden, Bordnetz, Antrieb, Fahrt, Zellspannungen und Modultemperaturen.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)

            if let report = model.vehicleReport {
                if report.status == .collecting {
                    ProgressView(value: Double(report.checked), total: Double(VehicleReport.totalChecks)) {
                        Text("\(report.checked) von \(VehicleReport.totalChecks) Messpunkten geprüft")
                            .font(.subheadline)
                    }
                    .tint(accent)
                    Button("Erfassung abbrechen", action: model.cancelReport)
                        .buttonStyle(DashboardButton(primary: false))
                } else {
                    reportSummary(report)
                    if report.hasValues {
                        Button { export(report) } label: {
                            Label("PDF speichern", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(DashboardButton(primary: true))
                    }
                }
            }

            if model.vehicleReport?.status != .collecting {
                Button(model.vehicleReport == nil ? "Bericht erfassen" : "Neuen Bericht erfassen") {
                    exportError = nil
                    model.startReport()
                }
                .buttonStyle(DashboardButton(primary: model.vehicleReport?.hasValues != true))
                .disabled(!model.canStartReport)
                if model.scanningModules {
                    Text("Sobald die laufende Modulmessung beendet ist, kannst du einen Bericht erfassen.")
                        .font(.caption).foregroundStyle(muted)
                } else if model.phase != .live && model.phase != .demo {
                    Text("Verbinde den Adapter mit dem Fahrzeug, um einen Bericht zu erfassen.")
                        .font(.caption).foregroundStyle(muted)
                }
            }
            if let exportError {
                Text(exportError).font(.subheadline).foregroundStyle(demoColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
        .fileExporter(isPresented: $showsExport, document: document, contentType: .pdf, defaultFilename: filename) {
            if case .failure = $0 {
                exportError = "Der PDF-Bericht konnte nicht gespeichert werden."
            }
        }
    }

    private func reportSummary(_ report: VehicleReport) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if report.simulated {
                Text("Demodaten").font(.caption.weight(.semibold)).foregroundStyle(demoColor)
            }
            if report.status == .interrupted {
                Text("Erfassung unterbrochen · \(report.checked) von \(VehicleReport.totalChecks) Messpunkten")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(demoColor)
            } else {
                Text(report.hasValues ? "Bericht bereit" : "Keine Messwerte empfangen")
                    .font(.subheadline.weight(.semibold))
            }
            if report.hasValues {
                Text("\(report.measurementCount) Fahrzeug- und Adapterwerte · \(report.modules.cellCount) Zellgruppen · \(report.modules.sensorCount) Temperatursensoren")
                    .font(.caption)
                    .foregroundStyle(muted)
            }
        }
    }

    private func export(_ report: VehicleReport) {
        do {
            document = ReportDocument(data: try report.pdf())
            filename = report.filename
            exportError = nil
            showsExport = true
        } catch {
            exportError = "Der PDF-Bericht konnte nicht erstellt werden."
        }
    }
}

private struct ReportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
