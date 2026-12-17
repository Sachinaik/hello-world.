import AVFoundation
import SwiftUI
import Translation
import UIKit

/// The app's home screen: a full-screen live viewfinder with translation
/// overlays. No shutter button, no "start scanning" step.
struct LiveCameraView: View {
    @Binding var selectedTab: AppTab
    @State private var viewModel = CameraViewModel()
    @State private var settings = AppSettings.shared
    @State private var engine = AppleTranslationEngine.shared
    @State private var showsSettings = false
    @State private var isPinching = false
    @State private var focusPoint: CGPoint?
    @State private var focusPulse = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch viewModel.controller.authorization {
            case .authorized:
                scanner
            case .denied, .restricted:
                PermissionDeniedView()
            case .unknown:
                ProgressView()
                    .tint(.white)
                    .controlSize(.large)
            }
        }
        .statusBarHidden(false)
        .preferredColorScheme(.dark)
        .task { await viewModel.onAppear() }
        .onDisappear { viewModel.onDisappear() }
        // Keeps the on-device Danish → English session alive for as long as
        // this screen is visible; the engine pumps every translation through it.
        .translationTask(engine.configuration) { session in
            await engine.run(with: session)
        }
        .onChange(of: engine.isSessionLive) { _, _ in viewModel.refreshTranslationState() }
        .sheet(isPresented: $showsSettings) {
            NavigationStack { SettingsView() }
        }
    }

    // MARK: - Scanner

    private var scanner: some View {
        GeometryReader { proxy in
            ZStack {
                CameraPreviewView(controller: viewModel.controller)
                    .ignoresSafeArea()

                if viewModel.isFrozen, let image = viewModel.frozenImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .ignoresSafeArea()
                        .transition(.opacity)
                }

                // Translation overlays
                ForEach(viewModel.overlays) { item in
                    OverlayPill(item: item, loggingMode: settings.loggingMode) {
                        viewModel.saveTapped(item)
                    }
                    .frame(width: max(item.rect.width, 48), height: max(item.rect.height, 26))
                    .position(x: item.rect.midX, y: item.rect.midY)
                    .animation(.easeOut(duration: 0.18), value: item.rect)
                }

                if let focusPoint {
                    FocusReticle(pulse: focusPulse)
                        .position(focusPoint)
                        .allowsHitTesting(false)
                }

                VStack(spacing: 0) {
                    topStatus
                    Spacer(minLength: 0)
                    if let toast = viewModel.toast {
                        SaveToast(toast: toast)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    CameraControlBar(
                        settings: settings,
                        isFrozen: viewModel.isFrozen,
                        isTorchOn: viewModel.controller.isTorchOn,
                        zoomLabel: viewModel.zoomLabel,
                        savedCount: StorageManager.shared.totalEntries,
                        onFreeze: { withAnimation(.easeInOut(duration: 0.2)) { viewModel.toggleFreeze() } },
                        onTorch: { viewModel.toggleTorch() },
                        onHistory: { selectedTab = .history },
                        onSettings: { showsSettings = true },
                        onCycleMode: {
                            settings.loggingMode = settings.loggingMode == .smartAuto ? .tapToSave : .smartAuto
                            Haptics.freeze()
                        }
                    )
                    .background(
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.55), .black.opacity(0.75)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .ignoresSafeArea()
                    )
                }
                .animation(.spring(duration: 0.3), value: viewModel.toast)
            }
            .contentShape(Rectangle())
            .gesture(focusGesture)
            .simultaneousGesture(zoomGesture)
        }
    }

    // MARK: - Status

    private var topStatus: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                StatusChip(
                    systemImage: offlineIcon,
                    text: offlineText,
                    tint: offlineTint
                )
                if viewModel.isFrozen {
                    StatusChip(systemImage: "snowflake", text: "Frozen", tint: .cyan)
                }
                if viewModel.isProcessingFrozenFrame {
                    StatusChip(systemImage: "text.viewfinder", text: "Reading fine print…", tint: .white)
                }
                Spacer(minLength: 0)
            }

            if viewModel.offlineModelState == .needsDownload {
                Button {
                    viewModel.downloadOfflineLanguagePack()
                } label: {
                    Label("Download Danish for offline use", systemImage: "arrow.down.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            if viewModel.showsDanishUnsupportedWarning {
                StatusChip(
                    systemImage: "exclamationmark.triangle.fill",
                    text: "This device cannot recognise Danish text",
                    tint: .orange
                )
            }

            if let message = viewModel.statusMessage {
                StatusChip(systemImage: "info.circle", text: message, tint: .white)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var offlineIcon: String {
        switch viewModel.offlineModelState {
        case .installed: "bolt.horizontal.circle.fill"
        case .needsDownload: "arrow.down.circle"
        case .unsupported: "network"
        case .unknown: "ellipsis.circle"
        }
    }

    private var offlineText: String {
        switch viewModel.offlineModelState {
        case .installed: "Offline DA → EN"
        case .needsDownload: "Danish pack not downloaded"
        case .unsupported: settings.fallbackProvider == .none ? "Glossary only" : "API fallback"
        case .unknown: "Checking translation…"
        }
    }

    private var offlineTint: Color {
        switch viewModel.offlineModelState {
        case .installed: .green
        case .needsDownload: .yellow
        case .unsupported: .orange
        case .unknown: .white
        }
    }

    // MARK: - Gestures

    private var zoomGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                if !isPinching {
                    isPinching = true
                    viewModel.beginPinch()
                }
                viewModel.updatePinch(value.magnification)
            }
            .onEnded { _ in isPinching = false }
    }

    private var focusGesture: some Gesture {
        SpatialTapGesture(coordinateSpace: .local)
            .onEnded { value in
                viewModel.focus(at: value.location)
                focusPoint = value.location
                focusPulse = false
                withAnimation(.easeOut(duration: 0.45)) { focusPulse = true }
                Task {
                    try? await Task.sleep(for: .seconds(0.9))
                    focusPoint = nil
                }
            }
    }
}

// MARK: - Small pieces

private struct StatusChip: View {
    let systemImage: String
    let text: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct SaveToast: View {
    let toast: CameraViewModel.Toast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.isNew ? "checkmark.circle.fill" : "plus.circle.fill")
                .foregroundStyle(toast.isNew ? .green : .cyan)
                .font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.english.isEmpty ? toast.danish : toast.english)
                    .font(.subheadline.weight(.semibold))
                Text(toast.isNew ? "Added to master sheet" : "Already logged — counter updated")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 20)
    }
}

private struct FocusReticle: View {
    let pulse: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.yellow, lineWidth: 1.5)
            .frame(width: 72, height: 72)
            .scaleEffect(pulse ? 0.8 : 1.15)
            .opacity(pulse ? 0.9 : 0.2)
    }
}

private struct PermissionDeniedView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 54))
                .foregroundStyle(.secondary)
            Text("Camera access is off")
                .font(.title2.weight(.semibold))
            Text("DanskLens needs the camera to read Danish labels and signs. Turn it on in Settings › DanskLens › Camera.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: url)
                    .buttonStyle(.borderedProminent)
            }
        }
        .foregroundStyle(.white)
    }
}
