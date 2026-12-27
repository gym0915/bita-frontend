/**
 * [INPUT]: 依赖 SwiftUI、设置行、认证和同步协调器。
 * [OUTPUT]: 提供 SettingsView 和 SettingsViewModel。
 * [POS]: 会员卡显示账号和订阅状态。账号区提供退出与注销入口，汇总记录与图片的同步状态，并重试图片上传。Debug 开发区显示游标、队列、冲突和会话校验。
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
    @State private var syncToast: String?
    @State private var syncToastID = 0
    @State private var showsDeletion = false
    @State private var logoutCount = 0
    @State private var confirmsLogout = false
    @Environment(AppSession.self) private var session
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
                MembershipCard(name: authSession.user?.displayName, subtitle: authSession.user?.accountSubtitle)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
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
                informationRow(.privacy, title: "settings.privacy.title")
                    .listRowBackground(AppColor.surfaceCanvas)
                informationRow(.legal, title: "settings.legal.title")
                    .listRowBackground(AppColor.surfaceCanvas)
                Text("settings.information.message")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
                    .listRowBackground(AppColor.surfaceCanvas)
            } header: {
                settingsSectionTitle("关于")
            }
            if let user = authSession.user {
                Section {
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
            await pushNotifications.refreshAuthorizationStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await pushNotifications.refreshAuthorizationStatus() }
            }
        }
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
}

private struct MembershipCard: View {
    let name: String?
    let subtitle: String?
    private let gold = AppColor.membershipGold

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack {
                Text("食不食会员")
                    .font(AppTypography.membershipEditorialTitle)
                    .tracking(2)
                Spacer()
                Image("BrandNavigationBadge")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(gold)

            VStack(alignment: .leading, spacing: 5) {
                if let name {
                    Text(name)
                        .font(.headline)
                        .foregroundStyle(.white)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings-auth-account")

            Text("订阅暂未开放")
                .font(.caption.weight(.medium))
                .foregroundStyle(gold)
                .accessibilityIdentifier("settings-membership-status")
        }
        .padding(20)
        .background {
            ZStack {
                LinearGradient(colors: AppColor.membershipCardGradient,
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas { context, size in
                    for index in 0..<24 {
                        let step = CGFloat(index)
                        let rect = CGRect(x: size.width * 0.54 + step * 4,
                                          y: -size.height * 0.4 + step * 3,
                                          width: size.width * 0.72, height: size.height * 1.65)
                        context.stroke(Path(ellipseIn: rect), with: .color(gold.opacity(0.27)), lineWidth: 0.6)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(gold.opacity(0.32), lineWidth: 0.7)
                .padding(4)
                .allowsHitTesting(false)
        }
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
