import SightlineUI
import SwiftUI

struct PairingView: View {
    let model: ClientModel

    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var isPairing = false
    @State private var showScanner = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pair a Mac")
                        .font(SightlineTheme.titleFont(30))
                        .foregroundStyle(SightlineTheme.textPrimary)
                    Text("Scan the pairing QR code shown in Sightline on your Mac, or paste the code below. The Mac will ask you to approve the device.")
                        .font(.system(size: 14, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("If pairing fails with a Network error 1, enable Settings → Privacy & Security → Local Network → Sightline.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(SightlineTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    showScanner = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 20, weight: .medium))
                        Text("Scan QR Code")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                        Spacer()
                    }
                    .foregroundStyle(SightlineTheme.textPrimary)
                    .padding(16)
                    .background(
                        SightlineTheme.surface,
                        in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                            .strokeBorder(SightlineTheme.accent.opacity(0.4), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                SectionCard("Or paste the pairing code") {
                    TextEditor(text: $code)
                        .font(SightlineTheme.monoFont(13))
                        .foregroundStyle(SightlineTheme.textPrimary)
                        .frame(minHeight: 130)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(
                            SightlineTheme.surfaceElevated,
                            in: RoundedRectangle(cornerRadius: SightlineTheme.compactCornerRadius, style: .continuous)
                        )
                }

                Button {
                    Task { await pair() }
                } label: {
                    HStack {
                        if isPairing {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(isPairing ? "Pairing…" : "Pair")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(SightlineTheme.accent)
                .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isPairing)

                if let error = model.lastError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SightlineTheme.warning)
                        Text(error)
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(SightlineTheme.textPrimary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        SightlineTheme.warning.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: SightlineTheme.compactCornerRadius, style: .continuous)
                    )
                }
            }
            .padding(20)
        }
        .background(SightlineTheme.background.ignoresSafeArea())
        .navigationTitle("Pair")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showScanner) {
            NavigationStack {
                QRScannerView { scanned in
                    showScanner = false
                    code = scanned
                    Task { await pair() }
                }
                .ignoresSafeArea()
                .navigationTitle("Scan Pairing Code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            showScanner = false
                        }
                    }
                }
            }
        }
    }

    private func pair() async {
        isPairing = true
        let success = await model.pair(from: code)
        isPairing = false
        if success {
            dismiss()
        }
    }
}
