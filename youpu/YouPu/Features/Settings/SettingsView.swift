/**
 * [INPUT]: 依赖 SwiftUI、设置行、认证和同步协调器。
 * [OUTPUT]: 提供 SettingsView 和 SettingsViewModel。
 * [POS]: 账号区汇总记录与图片的同步状态，并重试图片上传。Debug 开发区显示游标、队列和会话校验。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import SwiftUI

#if DEBUG
private struct DevelopmentSyncSection: View {
    let userId: String
    let sync: SyncCoordinator
    let session: SessionCoordinator

    @State private var resetOutcome: ManualSyncOutcome?
    @State private var isVerifying = false
    @State private var result: SessionVerificationResult?

    var body: some View {
        Section {
            LabeledContent {
                Text(verbatim: userId)
                    .textSelection(.enabled)
            } label: {
                Text(verbatim: "当前账号 ID")
            }
            LabeledContent("网络状态") {
                Text(verbatim: session.isNetworkAvailable ? "在线" : "离线")
            }
            LabeledContent("syncCursor") { Text(sync.currentCursor.formatted()) }
            LabeledContent("待同步队列") {
                Text(verbatim: "queued \(sync.pendingCount) / failed \(sync.failedCount)")
            }
            Button("重置游标并重新全量拉取") {
                Task { resetOutcome = await sync.resetCursorAndPull() }
            }
            .disabled(sync.isSyncing)
            if case .failed(let message) = resetOutcome {
                Text(message)
            }
            Button {
                isVerifying = true
                Task {
                    result = await session.verifySessionNow()
                    isVerifying = false
                }
            } label: {
                Text(verbatim: "校验当前会话（/api/v1/me）")
            }
            .disabled(isVerifying)
            if let result {
                Text(verbatim: verificationStatus(result))
            }
        } header: {
            Text(verbatim: "开发同步验证")
        }
    }

    private func verificationStatus(_ result: SessionVerificationResult) -> String {
        switch result {
        case .valid: "会话有效"
        case .offline: "当前离线，已保留本地会话与待同步记录"
        case .revoked: "会话已失效"
        }
    }
}
#endif

struct SettingsView: View {
    let onBack: () -> Void
    private let authSession: SessionCoordinator
    private let recipeSync: SyncCoordinator?
    private let mediaUpload: MediaUploadCoordinator?
    private let onRetryMealSync: () -> Void
    @State private var syncToast: String?
    @State private var syncToastID = 0
    @State private var confirmsLogout = false
    @Environment(AppSession.self) private var session
    @State private var settings: SettingsViewModel
#if DEBUG
    @State private var connection: DeepSeekConnectionViewModel
    @State private var destination: SettingsDestination?
#endif

    init(dependencies: AppDependencies, recipeSync: SyncCoordinator? = nil, mediaUpload: MediaUploadCoordinator? = nil,
         onRetryMealSync: @escaping () -> Void = {}, onBack: @escaping () -> Void) {
        self.onBack = onBack
        authSession = dependencies.authSession
        self.recipeSync = recipeSync
        self.mediaUpload = mediaUpload
        self.onRetryMealSync = onRetryMealSync
#if DEBUG
        _connection = State(initialValue: DeepSeekConnectionViewModel(
            keyStore: dependencies.apiKeyStore,
            connectionTester: dependencies.aiConnectionTester
        ))
#endif
        _settings = State(initialValue: SettingsViewModel(
            recipeRepository: dependencies.recipeRepository
        ))
    }

    var body: some View {
        @Bindable var session = session

        Form {
            Section {
                SettingsPageTitle(title: "settings.title")
                if let user = authSession.user {
                    VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                        Text(user.displayName)
                            .qiShiTypography(.controlLabel)
                        Text(user.account)
                            .qiShiTypography(.caption)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings-auth-account")
                    .listRowBackground(QiShiColor.surfaceCanvas)

                    QiShiSettingsRow(icon: .settings, title: "auth.logout.action") {
                        confirmsLogout = true
                    }
                    .disabled(authSession.state == .loggingOut)
                    .accessibilityIdentifier("settings-auth-logout")
                    .listRowBackground(QiShiColor.surfaceCanvas)
                }
            }

            Section {
                dataSyncRow
                    .listRowBackground(QiShiColor.surfaceCanvas)
            }

            Section {
                QiShiSettingsRow(
                    icon: .screenAwake,
                    title: "settings.keepScreenAwake.title",
                    isOn: $session.keepScreenAwake
                )
                .listRowBackground(QiShiColor.surfaceCanvas)
                .accessibilityIdentifier("settings-keep-screen-awake")

                QiShiSettingsRow(
                    icon: .haptics,
                    title: "settings.haptics.title",
                    isOn: $session.hapticsEnabled
                )
                .listRowBackground(QiShiColor.surfaceCanvas)
                .accessibilityIdentifier("settings-haptics")
                .accessibilityHint("settings.haptics.hint")
                .onChange(of: session.hapticsEnabled) { _, _ in
                    session.emitFeedback(.selection)
                }

                storageSummary
                    .listRowBackground(QiShiColor.surfaceCanvas)
            } header: {
                settingsSectionTitle("settings.preferences.title")
            }

            Section {
                informationRow(.support, title: "settings.support.title")
                    .listRowBackground(QiShiColor.surfaceCanvas)
                informationRow(.privacy, title: "settings.privacy.title")
                    .listRowBackground(QiShiColor.surfaceCanvas)
                informationRow(.legal, title: "settings.legal.title")
                    .listRowBackground(QiShiColor.surfaceCanvas)
                Text("settings.information.message")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .listRowBackground(QiShiColor.surfaceCanvas)
            } header: {
                settingsSectionTitle("settings.information.title")
            }
#if DEBUG
            if let user = authSession.user, let recipeSync {
                DevelopmentSyncSection(userId: user.userId, sync: recipeSync, session: authSession)
            }
            Section {
                QiShiSettingsRow(
                    icon: .connection,
                    title: "settings.deepseek.development.title",
                    value: connection.isConfigured && connection.isVerified
                        ? "settings.deepseek.summary.configured"
                        : "settings.deepseek.summary.notConfigured",
                    action: { destination = .connection }
                )
                .listRowBackground(QiShiColor.surfaceCanvas)
                .accessibilityIdentifier("settings-deepseek-row")
            } header: {
                settingsSectionTitle("settings.deepseek.development.section")
            } footer: {
                Text("settings.deepseek.development.note")
            }
#endif
        }
        .authLogoutAlert(authSession, isPresented: $confirmsLogout)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, QiShiSpacing.regular, for: .scrollContent)
        .listSectionSpacing(.custom(QiShiSpacing.large))
        .background(QiShiColor.surfaceCanvas)
        .tint(QiShiColor.textPrimary)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbarRole(.editor)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                QiShiToolbarIconButton(icon: .back, accessibilityIdentifier: "settings-back") {
                    onBack()
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
#if DEBUG
        .navigationDestination(isPresented: destinationPresentation) {
            destinationView(destination)
        }
        .task { await connection.loadConfiguration() }
        .onDisappear { connection.cancelConnectionTest() }
#endif
        .overlay(alignment: .top) {
            if let syncToast {
                Text(syncToast)
                    .qiShiTypography(.bodyEmphasized)
                    .padding(QiShiSpacing.regular)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, QiShiSpacing.large)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("settings-sync-toast")
            }
        }
        .task(id: syncToastID) {
            guard syncToast != nil else { return }
            do {
                try await Task.sleep(for: .seconds(2.5))
                syncToast = nil
            } catch { }
        }
        .task { settings.loadStorageSummary() }
        .accessibilityIdentifier("settings-screen")
    }

    private var dataSyncRow: some View {
        let pending = recipeSync?.hasAnyUnsyncedChanges == true || mediaUpload?.hasPendingOrFailedUploads == true
        return VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            LabeledContent {
                Text(LocalizedStringKey(pending ? "settings.sync.pending" : "settings.sync.current"))
                    .foregroundStyle(QiShiColor.textSecondary)
            } label: {
                Text("settings.sync.title")
            }
            .qiShiTypography(.controlLabel)

            Text(LocalizedStringKey(pending ? "settings.sync.pending.description" : "settings.sync.current.description"))
                .qiShiTypography(.caption)
                .foregroundStyle(QiShiColor.textSecondary)

            if pending, let recipeSync {
                Button {
                    mediaUpload?.retryFailed()
                    onRetryMealSync()
                    Task {
                        if case .failed(let message) = await recipeSync.syncManually() {
                            syncToast = message
                            syncToastID += 1
                        }
                    }
                } label: {
                    HStack(spacing: QiShiSpacing.small) {
                        if recipeSync.isSyncing { ProgressView().controlSize(.small) }
                        Text("settings.sync.start")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(recipeSync.isSyncing)
                .accessibilityIdentifier("settings-sync-start")
            }
        }
        .accessibilityIdentifier("settings-data-sync")
    }

    private func settingsSectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .qiShiTypography(.sectionLabel)
            .foregroundStyle(QiShiColor.textSecondary)
    }

#if DEBUG
    private var destinationPresentation: Binding<Bool> {
        Binding(
            get: { destination != nil },
            set: { isPresented in
                if !isPresented { destination = nil }
            }
        )
    }

    @ViewBuilder
    private func destinationView(_ destination: SettingsDestination?) -> some View {
        switch destination {
        case .connection:
            ModelConnectionSettingsView(connection: connection)
        case nil:
            EmptyView()
        }
    }
#endif

    private var storageSummary: some View {
        HStack(spacing: QiShiSpacing.small) {
            QiShiIconView(icon: .storage, size: QiShiIconSize.regular, isDecorative: true)
                .frame(width: 32, height: 32)

            Text("settings.storage.title")
                .qiShiTypography(.controlLabel)
                .foregroundStyle(QiShiColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)

            storageValue
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var storageValue: some View {
        switch settings.storageState {
        case .loading:
            HStack(spacing: QiShiSpacing.small) {
                ProgressView()
                Text("settings.storage.loading")
                    .qiShiTypography(.callout)
            }
            .foregroundStyle(QiShiColor.textSecondary)
        case .loaded(let summary):
            HStack(spacing: QiShiSpacing.xSmall) {
                HStack(spacing: QiShiSpacing.xxSmall) {
                    Text(summary.recipeCount, format: .number)
                        .accessibilityIdentifier("settings-storage-recipe-count")
                    Text("settings.storage.recipeUnit")
                }
                Text("·")
                    .accessibilityHidden(true)
                if let bytes = summary.databaseBytes {
                    Text(bytes, format: .byteCount(style: .file))
                        .accessibilityIdentifier("settings-storage-database-size")
                } else {
                    Text("settings.storage.sizeUnavailable")
                        .accessibilityIdentifier("settings-storage-database-size")
                }
            }
            .qiShiTypography(.callout)
            .foregroundStyle(QiShiColor.textSecondary)
            .lineLimit(1)
        case .unavailable:
            Text("settings.storage.unavailable")
                .qiShiTypography(.callout)
                .foregroundStyle(QiShiColor.textSecondary)
                .lineLimit(1)
        }
    }

    private func informationRow(_ icon: QiShiIcon, title: LocalizedStringKey) -> some View {
        HStack(spacing: QiShiSpacing.small) {
            QiShiIconView(icon: icon, size: QiShiIconSize.regular, isDecorative: true)
                .frame(width: 32, height: 32)

            Text(title)
                .qiShiTypography(.controlLabel)
                .foregroundStyle(QiShiColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct SettingsPageTitle: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .qiShiTypography(.settingsTitle)
            .foregroundStyle(QiShiColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
            .listRowBackground(QiShiColor.surfaceCanvas)
            .listRowSeparator(.hidden)
    }
}

#if DEBUG
private enum SettingsDestination: Equatable {
    case connection
}

private struct ModelConnectionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var connection: DeepSeekConnectionViewModel

    var body: some View {
        DeepSeekConnectionSettingsView(connection: connection)
            .background(QiShiColor.surfaceCanvas)
            .tint(QiShiColor.textPrimary)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    QiShiToolbarIconButton(icon: .back, accessibilityIdentifier: "settings-connection-back") { dismiss() }
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}

private struct DeepSeekConnectionSettingsView: View {
    @Environment(AppSession.self) private var session
    @Bindable var connection: DeepSeekConnectionViewModel
    @FocusState private var isAPIKeyFieldFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: QiShiSpacing.large) {
                VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                    Text("settings.deepseek.screen.title")
                        .qiShiTypography(.displayLargeEditorial)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .accessibilityIdentifier("deepseek-settings-title")

                    Text("settings.deepseek.screen.subtitle")
                        .qiShiTypography(.callout)
                        .foregroundStyle(QiShiColor.textSecondary)
                }

                VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                    Text("settings.deepseek.key.label")
                        .qiShiTypography(.callout)
                        .foregroundStyle(QiShiColor.textPrimary)

                    Group {
                        if shouldShowKeyPreview {
                            Button {
                                isAPIKeyFieldFocused = true
                            } label: {
                                Text(connection.apiKeyPreview)
                                    .qiShiTypography(.body)
                                    .foregroundStyle(QiShiColor.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .privacySensitive()
                            .accessibilityLabel("settings.deepseek.key.preview.accessibility")
                            .accessibilityValue(Text(connection.apiKeyPreview))
                            .accessibilityHint("settings.deepseek.key.preview.hint")
                            .accessibilityIdentifier("deepseek-api-key-preview")
                        } else {
                            SecureField(
                                "settings.deepseek.key.placeholder",
                                text: $connection.apiKeyInput
                            )
                            .qiShiTypography(.body)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .privacySensitive()
                            .focused($isAPIKeyFieldFocused)
                            .accessibilityLabel("settings.deepseek.key.label")
                            .accessibilityIdentifier("deepseek-api-key")
                        }
                    }
                    .padding(.horizontal, QiShiSpacing.regular)
                    .padding(.vertical, QiShiSpacing.regular)
                    .background(QiShiColor.surfaceCanvas, in: keyFieldShape)
                    .overlay {
                        keyFieldShape.strokeBorder(
                            QiShiColor.borderSubtle,
                            lineWidth: QiShiBorder.standard
                        )
                    }
                }

                VStack(spacing: QiShiSpacing.small) {
                    if shouldShowSaveAction {
                        QiShiButton(role: .primary, action: {
                            Task {
                                await connection.saveKey()
                                isAPIKeyFieldFocused = false
                                if connection.status == .configured {
                                    session.emitFeedback(.success)
                                }
                            }
                        }) {
                            Text(connection.isConfigured ? "settings.deepseek.replace" : "settings.deepseek.save")
                        }
                        .disabled(connection.apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("deepseek-save-key")
                    }

                    if connection.isConfigured {
                        Button {
                            connection.testConnection()
                            Task {
                                await connection.waitForCurrentOperation()
                                switch connection.status {
                                case .connected:
                                    session.emitFeedback(.success)
                                case .failed:
                                    session.emitFeedback(.warning)
                                case .notConfigured, .configured, .testing:
                                    break
                                }
                            }
                        } label: {
                            Label("settings.deepseek.test", systemImage: "arrow.clockwise")
                                .qiShiTypography(.callout)
                                .foregroundStyle(QiShiColor.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(connection.status == .testing)
                        .accessibilityIdentifier("deepseek-test-connection")
                    }
                }

                connectionStatus

                if connection.isConfigured {
                    Button("settings.deepseek.delete", role: .destructive) {
                        Task {
                            await connection.deleteKey()
                            isAPIKeyFieldFocused = false
                            if connection.status == .notConfigured {
                                session.emitFeedback(.success)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(QiShiColor.statusError)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("deepseek-delete-key")
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.top, QiShiSpacing.large)
            .padding(.bottom, QiShiSpacing.xxLarge)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(QiShiColor.surfaceCanvas)
        .tint(QiShiColor.textPrimary)
        .onDisappear { connection.cancelConnectionTest() }
        .accessibilityIdentifier("settings-deepseek-screen")
    }

    private var shouldShowSaveAction: Bool {
        !connection.isConfigured
            || !connection.apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shouldShowKeyPreview: Bool {
        !isAPIKeyFieldFocused
            && (connection.isConfigured || !connection.apiKeyInput.isEmpty)
    }

    private var keyFieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
    }

    @ViewBuilder
    private var connectionStatus: some View {
        switch connection.status {
        case .notConfigured:
            statusText("settings.deepseek.status.notConfigured", symbol: "key")
        case .configured:
            EmptyView()
        case .testing:
            HStack(spacing: QiShiSpacing.small) {
                ProgressView()
                statusText("settings.deepseek.status.testing")
            }
        case .connected:
            statusText(
                "settings.deepseek.status.connected",
                symbol: "checkmark.circle.fill",
                color: QiShiColor.statusSuccess
            )
        case .failed(let error):
            statusText(
                LocalizedStringKey(error.localizationKey),
                symbol: "exclamationmark.triangle.fill",
                color: QiShiColor.statusError
            )
        }
    }

    private func statusText(
        _ key: LocalizedStringKey,
        symbol: String? = nil,
        color: Color = QiShiColor.textSecondary
    ) -> some View {
        HStack(spacing: QiShiSpacing.xSmall) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            Text(key)
                .qiShiTypography(.caption)
                .foregroundStyle(color)
                .accessibilityIdentifier("deepseek-connection-status")
        }
    }
}

#endif

@MainActor
@Observable
final class SettingsViewModel {
    enum StorageState: Equatable {
        case loading
        case loaded(RecipeStorageSummary)
        case unavailable
    }

    private let recipeRepository: any RecipeRepository
    private(set) var storageState: StorageState = .loading
    private var loadTask: Task<Void, Never>?

    init(recipeRepository: any RecipeRepository) {
        self.recipeRepository = recipeRepository
    }

    func loadStorageSummary() {
        if recipeRepository.prefersAsyncQueries {
            loadTask?.cancel()
            loadTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let summary = try await self.recipeRepository.storageSummaryAsync()
                    guard !Task.isCancelled else { return }
                    self.storageState = .loaded(summary)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.storageState = .unavailable
                }
            }
            return
        }

        do {
            storageState = .loaded(try recipeRepository.storageSummary())
        } catch {
            storageState = .unavailable
        }
    }
}

#if DEBUG
#Preview("Settings") {
    NavigationStack {
        SettingsView(dependencies: .preview, onBack: {})
            .environment(AppSession(preferencesStore: InMemoryAppPreferencesStore()))
    }
}
#endif
