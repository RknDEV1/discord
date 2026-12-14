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
    @AppStorage("dope.selectedBanner") private var banner = "dope1black.gif"

    @StateObject private var toasts = MTToastCenter()
    @State private var tab: DopeTab = .functions
    @State private var showBannerPicker = false
    @State private var showGate = false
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
                colors: [Color(hex: 0x17171F), Color(hex: 0x07070B)],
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
        .sheet(isPresented: $state.showActivation) { ActivationSheet() }
        .sheet(isPresented: $showBannerPicker) {
            DopeBannerPicker(selection: $banner)
                .environmentObject(toasts)
                .presentationDetents([.medium])
        }
        .overlay {
            if showGate {
                DopeLoginGate(isPresented: $showGate)
            }
        }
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
            showGate = !state.activation.isActivated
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
    static let modeSubtitle = "Alternar entre HS e HS + Antena"
    static let overlay = "Overlay"
    static let textures = "TEXTURAS"
    static let selected = "Selecionada"
    static let config = "CONFIG"
    static let statusCard = "Status da conta"
    static let active = "Ativo"
    static let key = "Key"
    static let keyMask = "KEY-XXXX-XXXX"
    static let copyKey = "   Copiar key"
    static let copied = "Key copiada"
    static let store = "    Loja oficial"
    static let validity = "Validade"
    static let remaining = "Tempo restante"
    static let device = "DISPOSITIVO"
    static let model = "Modelo"
    static let compatibility = "Compatibilidade"
    static let bannerTitle = "Banner da tela principal"
    static let chooseBanner = "Escolher banner da tela principal"
    static let injected = "Injetado com sucesso"
    static let removed = "Desinjetado com sucesso"
    static let loginTitle = "Entre para continuar"
    static let loginHelp = "Precisa de uma key? Clique aqui"
    static let enter = "Entrar"
    static let cancel = "Cancelar"
    static let themes = ["Preto", "Branco", "Vermelho", "Azul", "Aurora", "Fluorite"]
    static let functionNames = ["painel", "aimbot e esp", "120/144 fps", "assembly", "aimbot & esp"]
    static let textureNames = [
        "textura sielzada", "textura mordecai", "textura homem-aranha",
        "textura alien-x", "personagem santino", "personagem alok despertado"
    ]
}

// MARK: - Section label (MTBannerPanel accent bar)

private struct DopeSectionLabel: View {
    let title: String
    var accent: Color = .orange
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(accent)
                .frame(width: 3, height: 13)
            Text(title.uppercased())
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.8)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 6)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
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
    @AppStorage("dope.accentHex") private var accentHex: Int = 0xFF9500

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
                    AnimatedGIFView(resource: banner, aspect: 2.05)
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(DS.functions)
                                .font(.system(size: 20, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                            Text(DS.mode)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                        Spacer()
                        DopeStatusHUD(
                            text: state.activation.isActivated ? "online" : "offline",
                            color: state.activation.isActivated ? Theme.green : Theme.orange
                        )
                    }
                    .padding(14)
                }

                MTLiquidSegmented(
                    values: [0, 1],
                    title: { $0 == 0 ? "HS" : "HS + ANTENA" },
                    selection: $mode,
                    accent: accent
                )

                Text(DS.modeSubtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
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

                Text("evergarden \(state.version)")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
        }
    }
}

private struct DopeFunctionRow: View {
    let product: PatchProduct
    let status: PatchProductStatus
    let busy: Bool
    var tint: Color = .orange
    let onToggle: (Bool) -> Void

    @Environment(\.t) private var t

    private var enabled: Bool { status.isLoaded }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(t(product.titleKey))
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
                Text(t(product.subtitleKey))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if busy {
                MTProcessBadge(size: 24, tint: tint)
            } else {
                GlassSwitch(isOn: Binding(get: { enabled }, set: onToggle), tint: tint)
            }
        }
        .padding(12)
        .dopeGlass(radius: 16, tint: enabled ? tint : nil)
    }
}

// MARK: - Matches page (player functions)

private struct DopeMatchesView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var patches: PatchController
    @EnvironmentObject private var toasts: MTToastCenter
    @Environment(\.t) private var t
    @AppStorage("dope.accentHex") private var accentHex: Int = 0xFF9500

    private var accent: Color { Color(hex: UInt32(accentHex)) }

    private var products: [PatchProduct] {
        FreeFireCatalog.products(for: .partidas).filter { $0.id != "ever_asso" }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                Text(DS.matches)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .frame(maxWidth: .infinity, alignment: .leading)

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

                DopeSectionLabel(title: DS.textures, accent: accent)

                VStack(spacing: 9) {
                    ForEach(FreeFireCatalog.products(for: .texture)) { product in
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
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
        }
    }
}

@EnvironmentObject private var patches: PatchController
    @Environment(\.t) private var t

    @State private var query = ""
    @State private var targets: [PatchTarget] = []
    @State private var isLoading = false
    @State private var browseTarget: PatchTarget?

    private var filteredTargets: [PatchTarget] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return targets }
        return targets.filter {
            $0.displayName.localizedCaseInsensitiveContains(text)
                || $0.bundleID.localizedCaseInsensitiveContains(text)
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t("game.category.containers"))
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                        Text(t("container.pickHint"))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        MTHaptics.tap()
                        reload(force: true)
                    } label: {
                        if isLoading {
                            MTIndeterminateRing(size: 18, tint: Theme.orange)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading)
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    TextField(t("container.searchApps"), text: $query)
                        .font(.system(size: 12))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(MTGlassBackground(radius: 19, cut: 14, fill: 0.10))

                if isLoading && targets.isEmpty {
                    HStack(spacing: 8) {
                        MTIndeterminateRing(size: 16, tint: Theme.orange)
                        Text(t("container.loading"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                } else if filteredTargets.isEmpty {
                    Text(t("container.noApps"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 9) {
                        ForEach(filteredTargets, id: \.bundleID) { target in
                            containerRow(target)
                        }
                    }
                }

                Text("evergarden \(state.version)")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
        }
        .onAppear {
            // The scan walks every container and may request a grant per
            // unresolved directory, so it is cached briefly; the refresh
            // button forces a new pass.
            if targets.isEmpty { reload(force: true) }
        }
        .sheet(item: $browseTarget) { target in
            NavigationStack {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: icon(for: target))
                                .foregroundStyle(Theme.orange)
                            Text(target.bundleID)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                        }
                        ContainerFilesView(
                            target: target,
                            allowKernel: state.kernelApplicable
                        )
                        .id(target.bundleID)
                    }
                    .padding(14)
                }
                .background(
                    LinearGradient(
                        colors: [Color(hex: 0x17171F), Color(hex: 0x07070B)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()
                )
                .navigationTitle(target.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(t("common.close")) { browseTarget = nil }
                    }
                }
            }
        }
    }

    /// `bad_query_list` walks inode numbers up to two million when the sandbox
    /// blocks the directory read, so the scan must never run on the main
    /// thread. Results are cached briefly; the refresh button forces a new pass.
    private func reload(force: Bool = false) {
        guard !isLoading else { return }
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let found = AppState.availableContainers(forceRefresh: force)
            await MainActor.run {
                targets = found
                isLoading = false
                state.refreshPatches()
            }
        }
    }

    private func containerRow(_ target: PatchTarget) -> some View {
        let selected = state.patchTarget.bundleID == target.bundleID
        return Button {
            MTHaptics.select()
            browseTarget = target
            switch target {
            case .game:
                state.selectedContainer = nil
            case .container(let bundleID, let name):
                state.selectedContainer = .container(bundleID: bundleID, displayName: name)
            }
            state.refreshPatches()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(selected ? Color.orange.opacity(0.24) : Color.white.opacity(0.08))
                    Image(systemName: icon(for: target))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? Color.orange : Color.secondary)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(target.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(target.bundleID)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    if let root = UserDefaults.standard.string(
                        forKey: ContainerStore.escapeCachePrefix + target.bundleID
                    ) {
                        Text(root)
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.textSecondary.opacity(0.8))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if selected {
                    Text(t("container.selected"))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.orange)
                }
                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Color.green : Color.secondary)
            }
            .padding(11)
            .dopeGlass(radius: 16, tint: selected ? Theme.orange : nil)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: selected)
    }

    private func icon(for target: PatchTarget) -> String {
        switch target {
        case .game(.freeFire): return "flame.fill"
        case .game(.freeFireMax): return "crown.fill"
        case .container: return "shippingbox.fill"
        }
    }
}

// MARK: - Info page

private struct DopeInfoView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var toasts: MTToastCenter
    @Binding var banner: String
    @Binding var showBannerPicker: Bool

    @State private var revealKey = false
    @State private var keyCopied = false
    @State private var showAccentPicker = false
    @State private var tick = Date()
    @AppStorage("dope.themeIndex") private var themeIndex = 0
    @AppStorage("dope.accentHex") private var accentHex: Int = 0xFF9500

    private var accent: Color { Color(hex: UInt32(accentHex)) }

    private var theme: Int {
        DS.themes.indices.contains(themeIndex) ? themeIndex : 0
    }

    private let themeIcons = [
        "moon.fill", "sun.max.fill", "drop.fill",
        "drop.triangle.fill", "sparkles", "waveform.path.ecg"
    ]

    private var keyText: String {
        guard state.activation.isActivated else { return DS.keyMask }
        let stored = UserDefaults.standard.string(forKey: "discord.activation.key") ?? ""
        if revealKey { return stored }
        return state.activation.statusText
    }

    private var licenseExpiry: Date? {
        state.activation.expiresAt
            ?? state.activation.activatedAt?.addingTimeInterval(365 * 24 * 3600)
    }

    private var expiryText: String {
        guard let date = licenseExpiry else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM/yyyy HH:mm:ss"
        return formatter.string(from: date)
    }

    private var remainingInterval: TimeInterval {
        licenseExpiry?.timeIntervalSince(tick) ?? 0
    }

    private var remainingText: String {
        let seconds = Int(remainingInterval)
        guard seconds > 0 else { return "0d 00:00:00" }
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        return String(format: "%ldd %02ld:%02ld:%02ld", days, hours, minutes, secs)
    }

    private var remainingColor: Color {
        if remainingInterval <= 0 { return Theme.red }
        if remainingInterval < 86_400 { return Theme.orange }
        return Theme.textSecondary
    }

    private var licenseFraction: Double {
        guard let end = licenseExpiry else { return 0 }
        let start = state.activation.activatedAt ?? end.addingTimeInterval(-365 * 24 * 3600)
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return max(0, min(1, end.timeIntervalSince(tick) / total))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 15) {
                HStack(spacing: 13) {
                    MTAvatarMedallion(size: 58, accent: accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("evergarden")
                            .font(.system(size: 25, weight: .heavy, design: .rounded))
                        Text(state.deviceModel)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        MTHaptics.tap()
                        state.showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 10) {
                    Button {
                        let next = (theme + 1) % DS.themes.count
                        themeIndex = next
                        accentHex = [0x000000, 0xFFFFFF, 0xFF3B30, 0x0A84FF,
                                     0x7CE7B5, 0x9B8CFF][next]
                        MTHaptics.select()
                        toasts.show(.info("Tema alterado", DS.themes[next]))
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: themeIcons[theme])
                                .font(.system(size: 17))
                            Text(DS.themes[theme])
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                    }
                    .buttonStyle(MTGlassButtonStyle(radius: 16, tint: accent))
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                            MTHaptics.tap()
                            showAccentPicker = true
                        }
                    )

                    Button {
                        MTHaptics.tap()
                        showBannerPicker = true
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 17))
                            Text("Banner")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                    }
                    .buttonStyle(MTGlassButtonStyle(radius: 16, tint: accent))
                }

                VStack(spacing: 0) {
                    InfoRow(
                        icon: "checkmark.circle.fill",
                        title: DS.statusCard,
                        value: state.activation.isActivated ? DS.active : "—",
                        valueColor: state.activation.isActivated ? Theme.green : Theme.textSecondary
                    )
                    Divider().background(Color.white.opacity(0.08))

                    HStack(spacing: 10) {
                        Image(systemName: "key.fill").foregroundStyle(.orange).frame(width: 20)
                        Text(DS.key).font(.system(size: 12))
                        Spacer()
                        Text(keyText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        Button {
                            MTHaptics.tap()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                revealKey.toggle()
                            }
                        } label: {
                            Image(systemName: revealKey ? "eye.slash.fill" : "eye.fill")
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(height: 44)

                    Divider().background(Color.white.opacity(0.08))

                    Button {
                        let stored = UserDefaults.standard.string(forKey: "discord.activation.key") ?? ""
                        UIPasteboard.general.string = stored
                        MTHaptics.success()
                        toasts.show(.success(DS.copied))
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                            keyCopied = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                keyCopied = false
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.on.doc").foregroundStyle(.orange).frame(width: 20)
                            Text(DS.copyKey).font(.system(size: 12))
                            Spacer()
                            if keyCopied {
                                MTSuccessBadge(symbol: "checkmark", size: 24, tint: Theme.green)
                                    .transition(.scale.combined(with: .opacity))
                            } else {
                                Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .frame(height: 44)

                    Divider().background(Color.white.opacity(0.08))

                    Link(destination: URL(string: "https://discord.gg/ZAUR8CXVCJ")!) {
                        HStack(spacing: 10) {
                            Image(systemName: "cart.fill").foregroundStyle(.orange).frame(width: 20)
                            Text(DS.store).font(.system(size: 12))
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .frame(height: 44)

                    Divider().background(Color.white.opacity(0.08))

                    Button {
                        MTHaptics.tap()
                        if let product = FreeFireCatalog.product(id: "ever_reset_guest") {
                            state.setPatch(product, enabled: true)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.counterclockwise").foregroundStyle(.orange).frame(width: 20)
                            Text("Reset guest").font(.system(size: 12))
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .frame(height: 44)
                }
                .padding(.horizontal, 14)
                .dopeGlass(radius: 18)

                HStack(spacing: 12) {
                    MTRingProgress(
                        progress: licenseFraction,
                        size: 42,
                        tint: remainingColor
                    )
                    VStack(spacing: 0) {
                        InfoRow(icon: "calendar", title: DS.validity, value: expiryText)
                        Divider().background(Color.white.opacity(0.08))
                        InfoRow(
                            icon: "clock.fill",
                            title: DS.remaining,
                            value: remainingText,
                            valueColor: remainingColor
                        )
                    }
                }
                .padding(.horizontal, 14)
                .dopeGlass(radius: 18)

                VStack(spacing: 0) {
                    Text(DS.device)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 12)
                    InfoRow(icon: "iphone", title: DS.model, value: state.deviceModel)
                    Divider().background(Color.white.opacity(0.08))
                    InfoRow(icon: "gearshape.fill", title: "iOS", value: state.deviceOS)
                    Divider().background(Color.white.opacity(0.08))
                    InfoRow(
                        icon: "checkmark.shield.fill",
                        title: DS.compatibility,
                        value: state.exploitStatus == .unsupported ? "Não" : "Sim",
                        valueColor: state.exploitStatus == .unsupported ? Theme.red : Theme.green
                    )
                }
                .padding(.horizontal, 14)
                .dopeGlass(radius: 18)

                MTBannerPanel {
                    AnimatedGIFView(resource: "bkebe.gif", aspect: 2.1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            tick = now
        }
        .sheet(isPresented: $showAccentPicker) {
            ColorPicker("Accent", selection: Binding(
                get: { Color(hex: UInt32(accentHex)) },
                set: { color in accentHex = color.dopeHex }
            ))
            .padding()
            .presentationDetents([.height(180)])
        }
    }
}

private struct InfoRow: View {
    let icon: String
    let title: String
    let value: String
    var valueColor: Color = Theme.textSecondary

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.orange).frame(width: 20)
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

    private let options = [
        ("dope1black.gif", "Evergarden - Black"),
        ("dope2white.gif", "Evergarden - White"),
        ("eyesbanner.gif", "Eyes Banner"),
        ("evergarden2.gif", "Evergarden 8.0"),
        ("bkebe.gif", "Banner animado")
    ]

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(DS.bannerTitle)
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Button {
                    MTHaptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                }
                .buttonStyle(.plain)
            }

            MTBannerPanel {
                AnimatedGIFView(resource: selection, aspect: 2.2)
                    .frame(height: 104)
            }

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(options, id: \.0) { resource, title in
                        Button {
                            MTHaptics.select()
                            selection = resource
                            toasts.show(.success("Banner alterado", title))
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "film.fill")
                                    .foregroundStyle(selection == resource ? Theme.orange : Theme.textSecondary)
                                    .frame(width: 20)
                                Text(title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selection == resource {
                                    MTSuccessBadge(symbol: "checkmark", size: 24, tint: Theme.green)
                                }
                            }
                            .padding(12)
                        }
                        .buttonStyle(MTGlassButtonStyle(radius: 14, tint: selection == resource ? Theme.orange : nil))
                    }
                }
            }
        }
        .padding(16)
    }
}

// MARK: - Login gate (ASStatusView states)

private struct DopeLoginGate: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var state: AppState

    @State private var key = ""
    @State private var reveal = false
    @State private var checking = false
    @State private var success = false
    @State private var error: String?
    @State private var showHelp = false
    @State private var shake: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.66).ignoresSafeArea()

            VStack(spacing: 16) {
                AppTile(size: 62, letter: "D")

                Text("evergarden")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(.primary)

                if success {
                    MTSuccessBadge(symbol: "checkmark", size: 54, tint: Theme.green)
                    Text("Key ativada")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.green)
                } else {
                    Text(DS.loginTitle)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)

                    keyField

                    if let error {
                        Text(error)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.red)
                            .multilineTextAlignment(.center)
                    }

                    Button(action: submit) {
                        Text(checking ? "Verificando..." : DS.enter)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.orange)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7)
                            )
                            .opacity(checking ? 0.75 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(checking)
                }

                Button {
                    MTHaptics.tap()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showHelp.toggle()
                    }
                } label: {
                    Text(DS.loginHelp)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.orange)
                }
                .buttonStyle(.plain)

                if showHelp {
                    Link("Discord", destination: URL(string: "https://discord.gg/ZAUR8CXVCJ")!)
                        .font(.system(size: 11))
                }

                Button(DS.cancel) {
                    MTHaptics.tap()
                    isPresented = false
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .buttonStyle(.plain)
            }
            .padding(24)
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(hex: 0x0C0C10).opacity(0.52))
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.16), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
            }
            .overlay(alignment: .top) {
                Capsule()
                    .fill(Theme.orange)
                    .frame(width: 44, height: 3)
                    .padding(.top, 10)
            }
            .modifier(MTShakeEffect(animatableData: shake))
            .padding(.horizontal, 24)
            .shadow(color: Color.black.opacity(0.45), radius: 30, y: 14)

            if checking {
                Color.black.opacity(0.30).ignoresSafeArea()

                MTHUDView(
                    title: "Verificando...",
                    detail: "Validando sua key",
                    kind: .indeterminate,
                    square: true
                )
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                .zIndex(2)
            }
        }
        .transition(.opacity)
    }

    private var keyField: some View {
        HStack(spacing: 9) {
            Image(systemName: "key.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.orange)

            Group {
                if reveal {
                    TextField(DS.keyMask, text: $key)
                } else {
                    SecureField(DS.keyMask, text: $key)
                }
            }
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(.system(size: 13, design: .monospaced))

            Button {
                MTHaptics.tap()
                withAnimation(.easeInOut(duration: 0.16)) {
                    reveal.toggle()
                }
            } label: {
                Image(systemName: reveal ? "eye.slash.fill" : "eye.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)

            Button {
                if let value = UIPasteboard.general.string {
                    key = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    MTHaptics.tap()
                }
            } label: {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(MTGlassBackground(radius: 14, cut: 12, fill: 0.10))
    }

    private func submit() {
        guard !checking else { return }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            fail("Digite uma key válida.")
            return
        }

        error = nil
        withAnimation(.easeOut(duration: 0.18)) {
            checking = true
        }
        state.activation.key = trimmed

        Task { @MainActor in
            await state.activation.activate()
            if state.activation.isActivated {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.76)) {
                    checking = false
                    success = true
                }
                MTHaptics.success()
                try? await Task.sleep(nanoseconds: 900_000_000)
                withAnimation(.easeOut(duration: 0.22)) {
                    isPresented = false
                }
            } else {
                fail(state.activation.errorMessage ?? "Key inválida.")
            }
        }
    }

    private func fail(_ message: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            checking = false
        }
        error = message
        MTHaptics.error()
        withAnimation(.linear(duration: 0.4)) {
            shake += 1
        }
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
               "Verificando os componentes necessários..."]
    }

    private var progress: Double {
        Double(step + 1) / Double(max(1, steps.count))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.66).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    MTProcessBadge(size: 30, tint: Theme.orange)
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

                MTBarProgress(progress: progress, tint: Theme.orange)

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
            timer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { handle in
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
