import SwiftUI
import UIKit
import Combine

/// A SwiftUI replica of the `dope` injector shell found in Payload-2, now
/// rebuilt on the WA Business injector's glass stack: MTTabGlassView tab bar,
/// MTLiquidSegmentedControl mode picker, MTGlassSwitch rows, MTBannerPanel
/// banners, MTAvatarView medallion, MTProcessBadge HUD, ASNotificationIndicator
/// toasts and FCAlertView-style results. Every switch still drives the existing
/// patch engine.
struct DopeMainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var patches: PatchController
    @Environment(\.t) private var t
    @AppStorage("dope.selectedBanner") private var banner = "bkebe.gif"

    @StateObject private var toasts = MTToastCenter()
    @State private var tab: DopeTab = .functions
    @State private var showBannerPicker = false
    @State private var swipeDirection: CGFloat = 1

    @State private var hudName: String?
    @State private var hudRemoving = false
    @State private var hudVisible = false
    @State private var hudToken = 0
    @State private var hudWatchdog: Task<Void, Never>?
    @State private var pendingPatch: PendingPatch?
    @State private var patchResult: PatchResult?

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [Color(hex: 0x070B18), Color(hex: 0x02050D)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ZStack {
                switch tab {
                case .functions: DopeFunctionsView(banner: $banner)
                case .matches: DopeMatchesView()
                case .info: DopeInfoView(banner: $banner, showBannerPicker: $showBannerPicker)
                }
            }

            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 72)
            .id(tab)
            .transition(
                .asymmetric(
                    insertion: .offset(x: swipeDirection * 42).combined(with: .opacity),
                    removal: .offset(x: -swipeDirection * 42).combined(with: .opacity)
                )
            )
            .simultaneousGesture(pagingGesture)

            DopeTabBar(selection: $tab)
        }
        .environmentObject(toasts)
        .modifier(MTToastHost(center: toasts))
        .sheet(isPresented: $state.showSettings) { SettingsView() }
        .sheet(isPresented: $showBannerPicker) { DopeBannerPicker(selection: $banner)
                .environmentObject(toasts)
                .presentationDetents([.fraction(0.82), .large])
                .presentationDragIndicator(.visible) }
      
        .overlay {
            if hudVisible, let name = hudName {
                DopeProcessDialog(
                    name: name,
                    removing: hudRemoving,
                    onDismiss: { dismissHUD() }
                )
                .id(hudToken)
                .transition(.opacity)
            }
        }
        .overlay {
            if let patchResult {
                MTGlassAlert(
                    symbol: patchResult.ok ? "checkmark" : "xmark",
                    title: patchResult.title,
                    message: patchResult.body,
                    tint: patchResult.ok ? Theme.green : Theme.red,
                    okTitle: "OK",
                    onOK: {
                        withAnimation(.easeOut(duration: 0.18)) {
                            self.patchResult = nil
                        }
                    }
                )
                .transition(.opacity)
            }
        }
        .onAppear {
            state.refreshPatches()
            let normalized = GIFResource.fromString(banner).fileName
            if banner != normalized { banner = normalized }
        }
        .onChange(of: patches.busyProductID) { id in
            if let id {
                hudToken += 1
                hudName = FreeFireCatalog.product(id: id).map { t($0.titleKey) } ?? id
                hudRemoving = patches.busyAction == "restore"
                if let product = FreeFireCatalog.product(id: id) {
                    pendingPatch = PendingPatch(
                        product: product,
                        applying: patches.busyAction != "restore"
                    )
                } else {
                    pendingPatch = nil
                }
                withAnimation(.easeOut(duration: 0.16)) {
                    hudVisible = true
                }
                startHUDWatchdog()
            } else {
                hudWatchdog?.cancel()
                hudWatchdog = nil
                let completed = pendingPatch
                let token = hudToken
                // The injector keeps its process dialog on screen for a beat so
                // a fast apply still reads as a completed operation. The result
                // alert is shown only now, after the real work has finished.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
                    guard token == hudToken, patches.busyProductID == nil else { return }
                    withAnimation(.easeIn(duration: 0.2)) {
                        hudVisible = false
                    }
                    pendingPatch = nil
                    if let completed {
                        showResult(for: completed)
                    }
                }
            }
        }
    }

    /// A screenshot-free progress dialog must never trap the shell: the user can
    /// hide it at any time, and the watchdog hides it after 45 s if the pairing
    /// tunnel is still blocked. The patch task keeps running either way.
    private func dismissHUD() {
        hudWatchdog?.cancel()
        hudWatchdog = nil
        withAnimation(.easeOut(duration: 0.2)) {
            hudVisible = false
        }
        if patches.busyProductID != nil {
            toasts.show(.info(
                "Operação em andamento",
                "A injeção continua em segundo plano."
            ))
        }
    }

    private func startHUDWatchdog() {
        hudWatchdog?.cancel()
        let token = hudToken
        hudWatchdog = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled, hudToken == token, patches.busyProductID != nil else {
                return
            }
            withAnimation(.easeOut(duration: 0.2)) {
                hudVisible = false
            }
            toasts.show(.info(
                "Ainda processando",
                "A injeção continua em segundo plano."
            ))
        }
    }

    private func showResult(for pending: PendingPatch) {
        let title = t(pending.product.titleKey)
        let status = patches.status(for: pending.product)
        let matches = pending.applying ? status.isLoaded : !status.isLoaded
        let ok = patches.lastError == nil && matches

        let result: PatchResult
        if ok {
            result = PatchResult(
                title: pending.applying ? DS.injected : DS.removed,
                body: pending.applying
                    ? "\(title) foi injetada."
                    : "\(title) foi removida.",
                ok: true
            )
        } else {
            let error: String
            if case .unavailable(let message) = status {
                error = message
            } else if let last = patches.lastError {
                error = last
            } else {
                error = "Não foi possível concluir a operação."
            }
            result = PatchResult(
                title: "Falha na operação",
                body: error.count > 240 ? String(error.prefix(239)) + "…" : error,
                ok: false
            )
        }

        withAnimation(.easeOut(duration: 0.18)) {
            patchResult = result
        }
    }

    /// MTScrollPageController behaviour: a horizontal drag from a screen edge
    /// pages the shell, mirroring the injector's page controller without
    /// stealing drags from the liquid segmented control.
    private var pagingGesture: some Gesture {
        DragGesture(minimumDistance: 26)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                let width = UIScreen.main.bounds.width
                let fromEdge = value.startLocation.x <= 32 || value.startLocation.x >= width - 32
                guard fromEdge else { return }
                guard abs(dx) > 56, abs(dx) > abs(dy) * 1.5 else { return }
                let raw = tab.rawValue + (dx < 0 ? 1 : -1)
                guard let next = DopeTab(rawValue: raw) else { return }
                swipeDirection = dx < 0 ? 1 : -1
                MTHaptics.select()
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    tab = next
                }
            }
    }
}

// MARK: - Patch completion (shown only after the engine really finishes)

private struct PendingPatch {
    let product: PatchProduct
    let applying: Bool
}

private struct PatchResult: Equatable {
    let title: String
    let body: String
    let ok: Bool
}

// MARK: - Exact dope literals

private enum DS {
    static let functions = "FUNÇÕES"
    static let matches = "PARTIDAS"
    static let info = "Info"
    static let mode = "HS + ANTENA"
    static let modeSubtitle = "Alternar entre HS e HS com antena"
    static let overlay = "Overlay"
    static let textures = "TEXTURAS"
    static let selected = "Selecionada"
    static let config = "CONFIG"
    static let statusCard = "Status da conta"
    static let active = "Ativo"
    static let key = "Key"
    static let keyMask = "••••••••••••"
    static let copyKey = "Copiar key"
    static let copied = "Key copiada"
    static let store = "Loja oficial"
    static let validity = "Validade"
    static let remaining = "Tempo restante"
    static let device = "DISPOSITIVO"
    static let model = "Modelo"
    static let compatibility = "Compatibilidade"
    static let bannerTitle = "Banner da tela principal"
    static let chooseBanner = "Seleção de banner"
    static let injected = "Injetado com sucesso"
    static let removed = "Desinjetado com sucesso"
    static let conflictAlertTitle = "Outra textura está ativa"
    static let conflictAlertMessage = "Desative a textura atual antes de selecionar outra, para restaurar o arquivo correto."
    static let loginTitle = "Entre para continuar"
    static let loginDemo = "Mostrar key de demonstração"
    static let loginHelp = "Precisa de uma key?"
    static let enter = "Entrar"
    static let cancel = "Cancelar"
    static let themes = ["Preto", "Branco", "Vermelho", "Azul"]
    static let functionNames = ["painel", "aimbot e esp", "120/144 fps", "assembly"]
    static let textureNames = [
        "textura sielzada", "textura 2", "textura 3",
        "textura 4", "textura 5", "textura 1 passe + segundo"
    ]
}

// MARK: - Section label (injector standalone heading)

private struct DopeSectionLabel: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .heavy))
            .tracking(1.6)
            .foregroundStyle(Color(hex: 0xB8C4DE))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.top, 2)
    }
}

// MARK: - Functions page

private struct DopeFunctionsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var patches: PatchController
    @Binding var banner: String

    @State private var mode = 0
    @AppStorage("dope.accentHex") private var accentHex: Int = 0x6C9BFF

    private var accent: Color { Color(hex: UInt32(accentHex)) }

    private var headshotProducts: [PatchProduct] {
        let hsIDs = ["dope_hs_pescoco", "dope_hs_alto", "dope_hs_peito"]
        let antennaIDs = [
            "dope_hs_alto_antena", "dope_hs_pescoco_antena",
            "dope_hs_barriga_antena", "dope_antena_mao"
        ]
        let ids = mode == 0 ? hsIDs : antennaIDs
        return ids.compactMap { FreeFireCatalog.product(id: $0) }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                MTBannerPanel {
                    AnimatedGIFView(resource: GIFResource.fromString(banner), aspect: 2.05)
                }

                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Text(DS.functions)
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .tracking(0.2)
                        Spacer(minLength: 8)
                        Button {
                            MTHaptics.select()
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                mode = mode == 0 ? 1 : 0
                            }
                        } label: {
                            Text("hs")
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background {
                                    ZStack {
                                        Circle().fill(.ultraThinMaterial)
                                        Circle().fill(Color(hex: 0x142642).opacity(0.82))
                                        Circle().fill(accent.opacity(mode == 0 ? 0.12 : 0.26))
                                        Circle().strokeBorder(
                                            accent.opacity(mode == 0 ? 0.55 : 0.92),
                                            lineWidth: 1
                                        )
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Alternar modo HS / HS com antena")
                    }
                    .padding(.horizontal, 2)

                    VStack(spacing: 9) {
                        ForEach(headshotProducts) { product in
                            DopeFunctionRow(
                                product: product,
                                status: patches.status(for: product),
                                busy: patches.busyProductID == product.id,
                                tint: accent
                            ) { enabled in
                                state.setPatch(product, enabled: enabled)
                            }
                            .disabled(patches.isBusy)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
    }
}

private struct DopeInfoView: View {
    @EnvironmentObject private var state: AppState
    @Binding var banner: String
    @Binding var showBannerPicker: Bool

    @State private var showAccentPicker = false
    @AppStorage("dope.accentHex") private var accentHex: Int = 0xD94CFF

    private var accent: Color {
        Color(hex: UInt32(accentHex))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                HStack(spacing: 13) {
                    AppTile(size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("EVERGARDEN")
                            .font(.system(size: 21, weight: .heavy))
                        Text("Device information")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    CircleIconButton(systemName: "gearshape.fill") {
                        state.showSettings = true
                    }
                }

                VStack(spacing: 0) {
                    InfoRow(icon: "iphone", title: "Device", value: state.deviceModel)
                    Divider().background(Theme.border)
                    InfoRow(icon: "gearshape", title: "iOS version", value: state.deviceOS)
                    Divider().background(Theme.border)
                    InfoRow(
                        icon: "checkmark.shield",
                        title: "Kernel compatibility",
                        value: state.exploitStatus == .unsupported ? "Unsupported" : "Available",
                        valueColor: state.exploitStatus == .unsupported ? Theme.red : Theme.green
                    )
                    Divider().background(Theme.border)
                    InfoRow(icon: "square.stack.3d.up", title: "Installed patches", value: "\(state.packageCount)")
                    Divider().background(Theme.border)
                    InfoRow(icon: "archivebox", title: "Backups", value: "\(state.backupCount)")
                }
                .padding(.horizontal, 14)
                .dopeGlass(radius: 18)

                HStack(spacing: 10) {
                    Button {
                        showAccentPicker = true
                        MTHaptics.tap()
                    } label: {
                        Label("Accent color", systemImage: "paintpalette")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                    }
                    .buttonStyle(MTGlassButtonStyle(radius: 14, tint: accent))

                    Button {
                        showBannerPicker = true
                        MTHaptics.tap()
                    } label: {
                        Label("Change banner", systemImage: "photo")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                    }
                    .buttonStyle(MTGlassButtonStyle(radius: 14, tint: accent))
                }

                Button {
                    MTHaptics.tap()
                    if let product = FreeFireCatalog.product(id: "ever_reset_guest") {
                        state.setPatch(product, enabled: true)
                    }
                } label: {
                    Label("Reset guest", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                }
                .buttonStyle(MTGlassButtonStyle(radius: 14, tint: accent))

                MTBannerPanel {
                    AnimatedGIFView(resource: GIFResource.fromString(banner), aspect: 2.1)
                }

                Text("EVERGARDEN • \(state.version)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .sheet(isPresented: $showAccentPicker) {
            ColorPicker("Accent color", selection: Binding(
                get: { accent },
                set: { accentHex = $0.dopeHex }
            ))
            .padding()
            .presentationDetents([.height(180)])
        }
    }
}

private struct DopeFunctionRow: View {
    let product: PatchProduct
    let status: PatchProductStatus
    let busy: Bool
    var tint: Color = Theme.dopeBlue
    let onToggle: (Bool) -> Void

    @Environment(\.t) private var t

    private var enabled: Bool { status.isLoaded }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(t(product.titleKey))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(t(product.subtitleKey))
                    .font(.system(size: 10))
                    .foregroundStyle(Color(hex: 0xA9B8D8))
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if busy {
                MTProcessBadge(size: 24, tint: tint)
            } else {
                GlassSwitch(isOn: Binding(get: { enabled }, set: onToggle), tint: tint)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .dopeGlass(
            radius: 0,
            cut: 12,
            opacity: 0.16,
            tint: enabled ? tint : Color(hex: 0x7F93BB),
            focused: enabled
        )
    }
}

// MARK: - Matches page (player functions)

private struct DopeMatchesView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var patches: PatchController
    @EnvironmentObject private var toasts: MTToastCenter
    @Environment(\.t) private var t
    @AppStorage("dope.accentHex") private var accentHex: Int = 0x6C9BFF
    @State private var showTextureConflict = false

    private var accent: Color { Color(hex: UInt32(accentHex)) }

    private var products: [PatchProduct] {
        ["ever_assem3", "ever_reset_guest"].compactMap { FreeFireCatalog.product(id: $0) }
    }

    private func anotherTextureIsLoaded(than product: PatchProduct) -> Bool {
        FreeFireCatalog.products(for: .texture).contains { other in
            other.id != product.id && patches.status(for: other).isLoaded
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                VStack(spacing: 9) {
                    ForEach(products) { product in
                        DopeFunctionRow(
                            product: product,
                            status: patches.status(for: product),
                            busy: patches.busyProductID == product.id,
                            tint: accent
                        ) { enabled in
                            state.setPatch(product, enabled: enabled)
                            let label = t(product.titleKey)
                            toasts.show(
                                enabled
                                    ? .success(DS.injected, label)
                                    : .info(DS.removed, label)
                            )
                        }
                    }
                }

                DopeSectionLabel(title: DS.textures)

                VStack(spacing: 9) {
                    ForEach(FreeFireCatalog.products(for: .texture)) { product in
                        DopeFunctionRow(
                            product: product,
                            status: patches.status(for: product),
                            busy: patches.busyProductID == product.id,
                            tint: accent
                        ) { enabled in
                            if enabled && anotherTextureIsLoaded(than: product) {
                                showTextureConflict = true
                                return
                            }
                            state.setPatch(product, enabled: enabled)
                            let label = t(product.titleKey)
                            toasts.show(
                                enabled
                                    ? .success(DS.injected, label)
                                    : .info(DS.removed, label)
                            )
                        }
                    }
                }

            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .alert(isPresented: $showTextureConflict) {
            Alert(
                title: Text(DS.conflictAlertTitle),
                message: Text(DS.conflictAlertMessage),
                dismissButton: .default(Text("OK"))
            )
        }
    }
}

private struct InfoRow: View {
    let icon: String
    let title: String
    let value: String
    var valueColor: Color = Theme.textSecondary
    var tint: Color = Theme.dopeBlue

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 20)
            Text(title).font(.system(size: 12))
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
        .frame(height: 42)
    }
}

// MARK: - Banner picker

private struct DopeBannerPicker: View {
    @Binding var selection: String
    @EnvironmentObject private var toasts: MTToastCenter
    @Environment(\.dismiss) private var dismiss

    private var current: GIFResource {
        GIFResource.fromString(selection)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(DS.bannerTitle)
                        .font(.system(size: 17, weight: .bold))
                    Text("Escolha o GIF que aparece na aba Funções.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button {
                    MTHaptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fechar seleção de banner")
            }

            MTBannerPanel {
                AnimatedGIFView(resource: current, aspect: 2.15)
                    .frame(height: 118)
            }

            ScrollView(showsIndicators: false) {
                VStack(spacing: 9) {
                    ForEach(GIFResource.allBanners, id: \.self) { resource in
                        Button {
                            MTHaptics.select()
                            selection = resource.fileName
                            toasts.show(.success("Banner alterado", resource.title))
                            dismiss()
                        } label: {
                            HStack(spacing: 11) {
                                GIFThumbnailView(resource: resource)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(resource.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(resource.fileName)
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer(minLength: 6)
                                if current == resource {
                                    MTSuccessBadge(symbol: "checkmark", size: 24, tint: Theme.green)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MTGlassButtonStyle(radius: 14, tint: current == resource ? Theme.dopeBlue : nil))
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(16)
    }
}

// MARK: - Process HUD (MTProcessBadgeView + ASBarProgressView)

private struct DopeProcessDialog: View {
    let name: String
    var removing: Bool = false
    var onDismiss: (() -> Void)? = nil

    @State private var step = 0
    @State private var timer: Timer?

    private var steps: [String] {
        removing
            ? ["Preparando a restauração de \(name)...",
               "Localizando o backup original...",
               "Restaurando o arquivo anterior...",
               "Verificando o resultado da remoção..."]
            : ["Preparando \(name)...",
               "Verificando os componentes necessários...",
               "Baixando e validando o arquivo...",
               "Gravando no destino selecionado...",
               "Aguardando a confirmação da operação...",
               "Preparando a remoção de \(name)...",
               "Localizando o arquivo injetado...",
               "Apagando o arquivo do container...",
               "Verificando se o arquivo foi removido...",
               "Preparando a restauração de \(name)...",
               "Localizando o backup original...",
               "Restaurando o arquivo anterior...",
               "Verificando o resultado da restauração..."]
    }

    private var progress: Double {
        Double(step + 1) / Double(max(1, steps.count))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.66).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    MTProcessBadge(size: 30, tint: Theme.dopeBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(removing ? "Removendo" : "Injetando") \(name)")
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .foregroundStyle(.primary)
                        Text(removing ? "Restaurando o backup original" : "Aplicando o pacote no container")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 4)
                }

                MTBarProgress(progress: progress, tint: Theme.dopeBlue)

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(0..<steps.count, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(index < step ? Theme.green.opacity(0.18) : Color.white.opacity(0.08))
                                    .frame(width: 16, height: 16)
                                if index < step {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8, weight: .black))
                                        .foregroundStyle(Theme.green)
                                } else {
                                    Text("\(index + 1)")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            Text(steps[index])
                                .font(.system(size: 12, weight: index == step ? .semibold : .regular, design: .monospaced))
                                .foregroundStyle(index <= step ? Color.primary : Theme.textSecondary.opacity(0.45))
                        }
                        .opacity(index <= step ? 1 : 0.4)
                    }
                }

                Text(removing
                     ? "Não feche o app enquanto a remoção está em andamento."
                     : "Não feche o app enquanto a injeção está em andamento.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(20)
            .frame(maxWidth: 340, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(hex: 0x0C0C10).opacity(0.50))
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
            }
            .padding(.horizontal, 28)
            .shadow(color: Color.black.opacity(0.45), radius: 30, y: 14)
        }
        .onAppear {
            timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { handle in
                DispatchQueue.main.async {
                    if step < steps.count - 1 {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            step += 1
                        }
                        MTHaptics.tap()
                    } else {
                        handle.invalidate()
                    }
                }
            }
        }
        .onDisappear {
            timer?.invalidate()
            timer = nil
            onDismiss?()
        }
    }
}