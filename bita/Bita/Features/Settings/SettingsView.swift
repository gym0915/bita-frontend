/**
 * [INPUT]: 依赖 SwiftUI、UIKit 剪贴板、OpenURLAction、设置行、认证、同步协调器、SubscriptionManager 与 MembershipPaywallView。
 * [OUTPUT]: 提供 SettingsView 和 SettingsViewModel。
 * [POS]: 会员卡与会员额度分组实时展示账号订阅档位、AI 剩余额度、宽限期提醒。账号区提供短 ID 复制、Apple 订阅管理、退出与注销入口，汇总记录与图片的同步状态。Debug 开发区显示游标、队列、冲突和会话校验。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import SwiftUI
import UIKit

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
            .accessibilityIdentifier("settings-debug-reset-sync-cursor")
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
            .accessibilityIdentifier("settings-debug-verify-session")
            if !sync.conflictLog.entries.isEmpty {
                DisclosureGroup("最近同步冲突") {
                    ForEach(sync.conflictLog.entries.reversed()) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: "\(entry.entityType.rawValue) · \(entry.outcome)")
                            Text(verbatim: entry.entityId.uuidString.lowercased())
                                .textSelection(.enabled)
                            if !entry.blocks.isEmpty {
                                Text(verbatim: entry.blocks.joined(separator: "、"))
                            }
                            Text(entry.date, format: .dateTime.month().day().hour().minute().second())
                        }
                        .font(.caption)
                    }
                }
            }
            if let result {
                Text(verbatim: verificationStatus(result))
            }
        } header: {
            Label("同步诊断 · DEBUG", systemImage: "ladybug")
                .font(.caption.bold())
                .foregroundStyle(AppColor.brandPrimary)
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
    private let pushNotifications: PushNotificationCoordinator
    private let recipeSync: SyncCoordinator?
    private let mediaUpload: MediaUploadCoordinator?
    private let onRetryMealSync: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var copyIDCount = 0
    @State private var syncToast: String?
    @State private var syncToastID = 0
    @State private var showsDeletion = false
    @State private var showsPaywall = false
    private let subscriptionURL = URL(string: "https://apps.apple.com/account/subscriptions")!
    @State private var presentedLegalDocument: LegalDocumentKind?
    @State private var logoutCount = 0
    @State private var confirmsLogout = false
    @Environment(AppSession.self) private var session
    @Environment(SubscriptionManager.self) private var subscriptions: SubscriptionManager?
    @State private var settings: SettingsViewModel

    init(dependencies: AppDependencies, recipeSync: SyncCoordinator? = nil, mediaUpload: MediaUploadCoordinator? = nil,
         onRetryMealSync: @escaping () -> Void = {}, onBack: @escaping () -> Void) {
        self.onBack = onBack
        authSession = dependencies.authSession
        pushNotifications = dependencies.pushNotifications
        self.recipeSync = recipeSync
        self.mediaUpload = mediaUpload
        self.onRetryMealSync = onRetryMealSync
        _settings = State(initialValue: SettingsViewModel(
            recipeRepository: dependencies.recipeRepository
        ))
    }

    var body: some View {
        @Bindable var session = session

        Form {
            Section {
                SettingsMembershipCard(
                    name: authSession.user?.displayName,
                    subtitle: authSession.user?.accountSubtitle,
                    shortId: authSession.user?.shortId,
                    subscriptions: subscriptions,
                    onCopyShortId: {
                        guard let shortId = authSession.user?.shortId else { return }
                        UIPasteboard.general.string = shortId
                        copyIDCount += 1
                        syncToast = "已复制 ID"
                        syncToastID += 1
                    }
                ) {
                    session.emitFeedback(.selection)
                    showsPaywall = true
                }
                .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: copyIDCount)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if let subscriptions {
                SettingsMembershipSection(
                    subscriptions: subscriptions,
                    onOpenPaywall: {
                        session.emitFeedback(.selection)
                        showsPaywall = true
                    },
                    onManageSubscriptions: {
                        openURL(subscriptionURL)
                    },
                    onOpenLegal: { kind in
                        presentedLegalDocument = kind
                    }
                )
            }

            Section {
                AppSettingsRow(
                    icon: .screenAwake,
                    title: "settings.keepScreenAwake.title",
                    isOn: $session.keepScreenAwake
                )
                .listRowBackground(AppColor.surfaceCanvas)
                .accessibilityIdentifier("settings-keep-screen-awake")

                AppSettingsRow(
                    icon: .haptics,
                    title: "settings.haptics.title",
                    isOn: $session.hapticsEnabled
                )
                .listRowBackground(AppColor.surfaceCanvas)
                .accessibilityIdentifier("settings-haptics")
                .accessibilityHint("settings.haptics.hint")
                .onChange(of: session.hapticsEnabled) { _, _ in
                    session.emitFeedback(.selection)
                }

                storageSummary
                    .listRowBackground(AppColor.surfaceCanvas)
            } header: {
                settingsSectionTitle("偏好")
            }

            Section {
                dataSyncRow
                    .listRowBackground(AppColor.surfaceCanvas)
                notificationSettingsRow
                    .listRowBackground(AppColor.surfaceCanvas)
            } header: {
                settingsSectionTitle("同步与提醒")
            }

            Section {
                informationRow(.support, title: "settings.support.title")
                    .listRowBackground(AppColor.surfaceCanvas)
                legalLinkRow(.privacy, title: "settings.privacy.title", kind: .privacy)
                    .listRowBackground(AppColor.surfaceCanvas)
                legalLinkRow(.legal, title: "settings.legal.title", kind: .terms)
                    .listRowBackground(AppColor.surfaceCanvas)
            } header: {
                settingsSectionTitle("关于")
            }
            if let user = authSession.user {
                Section {
                    if let shortId = user.shortId {
                        Button {
                            UIPasteboard.general.string = shortId
                            copyIDCount += 1
                            syncToast = "已复制 ID"
                            syncToastID += 1
                        } label: {
                            HStack {
                                Text(verbatim: "ID: \(shortId)")
                                    .appTypography(.body)
                                    .monospacedDigit()
                                Spacer()
                                Image(systemName: "doc.on.doc")
                                    .foregroundStyle(AppColor.brandPrimary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("复制 ID")
                        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: copyIDCount)
                        .listRowBackground(AppColor.surfaceCanvas)
                    }
                    AppSettingsRow(icon: .settings, title: "管理 Apple 订阅") {
                        openURL(subscriptionURL)
                    }
                    .accessibilityIdentifier("settings-manage-subscriptions")
                    .listRowBackground(AppColor.surfaceCanvas)

                    AppSettingsRow(icon: .settings, title: "auth.logout.action") {
                        logoutCount = authSession.pendingChangesCounter(user.userId)
                        confirmsLogout = true
                    }
                    .disabled(authSession.state == .loggingOut)
                    .accessibilityIdentifier("settings-auth-logout")
                    .listRowBackground(AppColor.surfaceCanvas)

                    AppSettingsRow(icon: .deleteMenu, title: "注销账号") {
                        showsDeletion = true
                    }
                    .accessibilityIdentifier("settings-delete-account")
                    .listRowBackground(AppColor.surfaceCanvas)
                } header: {
                    settingsSectionTitle("账号")
                }
            }
#if DEBUG
            if let user = authSession.user, let recipeSync {
                DevelopmentSyncSection(userId: user.userId, sync: recipeSync, session: authSession)
            }
#endif
        }
        .navigationDestination(isPresented: $showsDeletion) {
            if let user = authSession.user {
                AccountDeletionView(session: authSession, user: user)
            }
        }
        .authLogoutAlert(authSession, isPresented: $confirmsLogout, count: logoutCount)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, AppSpacing.regular, for: .scrollContent)
        .listSectionSpacing(.custom(16))
        .background(AppColor.surfaceSubtle)
        .tint(AppColor.textPrimary)
        .navigationTitle("settings.title")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbarRole(.editor)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                AppToolbarIconButton(icon: .back, accessibilityIdentifier: "settings-back") {
                    onBack()
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .overlay(alignment: .top) {
            if let syncToast {
                Text(syncToast)
                    .appTypography(.bodyEmphasized)
                    .padding(AppSpacing.regular)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, AppSpacing.large)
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
        .task {
            settings.loadStorageSummary()
            async let pushTask: () = pushNotifications.refreshAuthorizationStatus()
            async let subTask: () = subscriptions?.refresh() ?? ()
            _ = await (pushTask, subTask)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await pushNotifications.refreshAuthorizationStatus()
                    await subscriptions?.refresh()
                }
            }
        }
        .sheet(isPresented: $showsPaywall) {
            if let subscriptions {
                MembershipPaywallView()
                    .environment(subscriptions)
            }
        }
        .sheet(item: $presentedLegalDocument) { kind in
            LegalDocumentSheet(kind: kind)
        }
        .membershipPromptHost(isSuppressed: showsPaywall)
        .accessibilityIdentifier("settings-screen")
    }

    private var notificationSettingsRow: some View {
        Button {
            if pushNotifications.authorizationStatus == .notDetermined {
                Task { await pushNotifications.requestPermissionFromSettings() }
            } else if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            VStack(alignment: .leading, spacing: AppSpacing.small) {
                LabeledContent {
                    Text(pushNotifications.isAuthorized ? "已开启" : "未开启")
                        .foregroundStyle(AppColor.textSecondary)
                } label: {
                    Text("任务完成提醒")
                }
                .appTypography(.controlLabel)

                Text(
                    pushNotifications.isAuthorized
                        ? "食谱整理或食记分析完成后推送提醒，点击可前往系统设置管理"
                        : "食谱整理或食记分析完成后推送提醒，点击开启"
                )
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-push-notifications")
    }

    private var dataSyncRow: some View {
        let pending = recipeSync?.hasAnyUnsyncedChanges == true || mediaUpload?.hasPendingOrFailedUploads == true
        return VStack(alignment: .leading, spacing: AppSpacing.small) {
            LabeledContent {
                Text(LocalizedStringKey(pending ? "settings.sync.pending" : "settings.sync.current"))
                    .foregroundStyle(AppColor.textSecondary)
            } label: {
                Text("settings.sync.title")
            }
            .appTypography(.controlLabel)

            Text(LocalizedStringKey(pending ? "settings.sync.pending.description" : "settings.sync.current.description"))
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)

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
                    HStack(spacing: AppSpacing.small) {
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
            .appTypography(.sectionLabel)
            .foregroundStyle(AppColor.textSecondary)
    }

    private var storageSummary: some View {
        HStack(spacing: AppSpacing.small) {
            AppIconView(icon: .storage, size: AppIconSize.regular, isDecorative: true)
                .frame(width: 32, height: 32)

            Text("settings.storage.title")
                .appTypography(.controlLabel)
                .foregroundStyle(AppColor.textPrimary)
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
            HStack(spacing: AppSpacing.small) {
                ProgressView()
                Text("settings.storage.loading")
                    .appTypography(.callout)
            }
            .foregroundStyle(AppColor.textSecondary)
        case .loaded(let summary):
            HStack(spacing: AppSpacing.xSmall) {
                HStack(spacing: AppSpacing.xxSmall) {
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
            .appTypography(.callout)
            .foregroundStyle(AppColor.textSecondary)
            .lineLimit(1)
        case .unavailable:
            Text("settings.storage.unavailable")
                .appTypography(.callout)
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(1)
        }
    }

    private func informationRow(_ icon: AppIcon, title: LocalizedStringKey) -> some View {
        HStack(spacing: AppSpacing.small) {
            AppIconView(icon: icon, size: AppIconSize.regular, isDecorative: true)
                .frame(width: 32, height: 32)

            Text(title)
                .appTypography(.controlLabel)
                .foregroundStyle(AppColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func legalLinkRow(_ icon: AppIcon, title: LocalizedStringKey, kind: LegalDocumentKind) -> some View {
        Button {
            presentedLegalDocument = kind
        } label: {
            HStack(spacing: AppSpacing.small) {
                AppIconView(icon: icon, size: AppIconSize.regular, isDecorative: true)
                    .frame(width: 32, height: 32)

                Text(title)
                    .appTypography(.controlLabel)
                    .foregroundStyle(AppColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                AppIconView(icon: .disclosure, size: AppIconSize.small, isDecorative: true, tint: AppColor.iconSecondary)
            }
            .frame(minHeight: AppTouchTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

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
