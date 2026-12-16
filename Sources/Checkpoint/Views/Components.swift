import SwiftUI
import AppKit

/// Icona di un'app (da percorso `.app`).
struct AppIconView: View {
    let path: String?
    var size: CGFloat = 28

    var body: some View {
        Image(nsImage: AppIconCache.icon(forPath: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

/// Pallino verde / rosso / arancione per lo stato di un permesso.
struct StatusDot: View {
    let state: PermissionState

    private var color: Color {
        switch state {
        case .granted: return .green
        case .denied: return .red
        case .notDetermined: return .orange
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .shadow(color: color.opacity(0.6), radius: 3)
    }
}

/// Riga di un permesso: indicatore di stato, descrizione e pulsanti per concederlo / aprire Impostazioni di Sistema.
struct PermissionRow: View {
    let title: String
    let detail: String
    let state: PermissionState
    let stateText: String
    let requestTitle: String
    let onRequest: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusDot(state: state)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.headline)
                    Text(stateText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(state == .granted ? Color.green : (state == .denied ? Color.red : Color.orange))
                }
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 6) {
                if state != .granted {
                    Button(requestTitle, action: onRequest)
                }
                Button("Apri Impostazioni di Sistema", action: onOpenSettings)
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}

/// Riga etichetta + slider + valore numerico.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var unit: String = ""
    /// Moltiplicatore per il valore mostrato (es. 100 per mostrare 0.9 come "90 %").
    var scale: Double = 1

    var body: some View {
        HStack {
            Text(title)
            Slider(value: $value, in: range, step: step)
            Text("\(Int((value * scale).rounded()))\(unit)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }
}
