import SwiftUI

private enum Route: Hashable {
    case process(String, MetricTab)
    case diskItem(String)
}

struct RootView: View {
    let store: MonitorStore
    let preferences: Preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var panelHeight: CGFloat = 720
    var onOpenSettings: (() -> Void)? = nil
    @State private var tab: MetricTab = .overview
    @State private var path: [Route] = []
    @State private var searchFocusToken = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                // Keep MainView mounted behind detail routes so search text,
                // expanded rows, chart freeze/range, and scroll offset survive Back/Esc.
                MainView(
                    store: store,
                    preferences: preferences,
                    tab: $tab,
                    searchFocusToken: $searchFocusToken,
                    onSelectProcess: { group in push(.process(group.id, tab)) },
                    onSelectDiskItem: { item in push(.diskItem(item.id)) },
                    onOpenSettings: onOpenSettings
                )
                .disabled(!path.isEmpty)
                .opacity(path.isEmpty ? 1 : 0)
                .allowsHitTesting(path.isEmpty)
                .accessibilityHidden(!path.isEmpty)

                if let route = path.last {
                    Group {
                        switch route {
                        case .process(let id, let sourceTab):
                            ProcessDetailView(
                                store: store, groupId: id,
                                initialTab: sourceTab == .memory ? .memory : .cpu,
                                onBack: pop
                            )
                            .id(id)
                        case .diskItem(let id):
                            DiskItemDetailView(store: store, itemId: id, onBack: pop, onDeleted: pop)
                                .id(id)
                        }
                    }
                    .background(AppBackground())
                    .transition(.opacity)
                }
            }
            .animation(Theme.pageAnimation, value: path)

            if let toast = store.toast {
                ToastBanner(toast: toast, onDismiss: { store.dismissToast(id: toast.id) })
                    .padding(.bottom, 12)
                    .zIndex(10)
            }
        }
        .background(AppBackground())
        .transaction {
            if reduceMotion || !store.isPanelVisible {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
        .preferredColorScheme(preferences.appearance.colorScheme)
        .onChange(of: preferences.visibleModules) {
            if !preferences.isModuleVisible(tab) {
                tab = .overview
                path.removeAll()
            }
        }
        .onChange(of: preferences.refreshRate) { store.synchronizePollingPreferences() }
        .frame(width: Theme.popoverWidth, height: panelHeight, alignment: .top)
        .clipped()

        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.escape], phases: .down) { press in
            guard
                PanelKeyboardPolicy.allowsNamedKey(
                    modifiers: press.modifiers, isEditingText: PanelKeyboardPolicy.textResponderIsActive
                )
            else { return .ignored }
            if !path.isEmpty {
                pop()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "012345")) { press in
            guard
                let match = PanelKeyboardPolicy.topic(
                    characters: press.characters, modifiers: press.modifiers,
                    isEditingText: PanelKeyboardPolicy.textResponderIsActive,
                    hasDetail: !path.isEmpty, topics: preferences.displayedTopics
                )
            else { return .ignored }
            tab = match
            return .handled
        }
        .onKeyPress(keys: [KeyEquivalent("f")], phases: .down) { press in
            if PanelKeyboardPolicy.allowsProcessSearch(
                modifiers: press.modifiers, hasDetail: !path.isEmpty, topic: tab)
            {
                searchFocusToken.toggle()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(keys: [KeyEquivalent("c")], phases: .down) { press in
            if press.modifiers.subtracting(.capsLock) == [.command, .shift] {
                store.copySnapshot()
                return .handled
            }
            return .ignored
        }
    }

    private func push(_ route: Route) {
        path.append(route)
    }

    private func pop() {
        _ = path.popLast()
    }
}

/// Stable panel chrome with an independently transitioning, scrollable topic page.
struct MainView: View {
    let store: MonitorStore
    var preferences: Preferences = .shared
    @Binding var tab: MetricTab
    @Binding var searchFocusToken: Bool
    @State private var searchText: String = ""
    let onSelectProcess: (ProcessGroup) -> Void
    let onSelectDiskItem: (DiskItem) -> Void
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            DashboardHeader(store: store, tab: tab, preferences: preferences, onOpenSettings: onOpenSettings)
                .padding(.horizontal, Theme.outerPadding)
                .padding(.vertical, 10)
            TabPillBar(selection: $tab, topics: preferences.displayedTopics)
                .padding(.horizontal, Theme.outerPadding)
                .padding(.bottom, 10)

            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: Theme.sectionGap) {
                        if tab != .overview {
                            DistrictHeader(store: store, tab: tab)
                        }
                        topicContent
                    }
                    .padding(.horizontal, Theme.outerPadding)
                    .padding(.bottom, Theme.outerPadding)
                }
                .id(tab)
                .transition(.opacity)
            }
            .animation(Theme.pageAnimation, value: tab)
            .clipped()
        }
        .frame(width: Theme.popoverWidth)
        .onChange(of: tab) { _, newTab in
            if newTab != .cpu && newTab != .memory { searchText = "" }
        }
    }

    @ViewBuilder private var topicContent: some View {
        switch tab {
        case .overview:
            OverviewView(
                store: store, preferences: preferences,
                onSelect: { target in
                    if preferences.isModuleVisible(target) { tab = target }
                })
        case .cpu:
            GraphCard(
                history: [],
                metric: .cpu,
                formatter: { String(format: "%.0f%%", $0) },
                fixedCeiling: 100,
                title: "CPU activity",
                timedHistory: store.cpuTimeline
            )
            PerCoreCPUCard(cores: store.hasCPUReading ? store.perCoreCPU : [])
            SearchField(text: $searchText, focusRequest: searchFocusToken)
            ProcessListCard(
                store: store,
                groups: store.processGroups,
                metric: .cpu,
                searchText: $searchText,
                onSelect: onSelectProcess
            )
            if let recorder = store.usageRecorder {
                CPUHistoryCard(recorder: recorder, preferences: preferences) { message, isError in
                    store.showToast(message, isError: isError)
                }
            }
            SystemFooterCard(info: store.systemInfo)

        case .memory:
            GraphCard(
                history: [],
                metric: .memory,
                formatter: { ByteFormatter.formatBytes($0) },
                fixedCeiling: Double(store.memoryTotal),
                title: "Memory footprint",
                timedHistory: store.memoryTimeline
            )
            MemoryBreakdownCard(breakdown: store.memoryBreakdown)
            SearchField(text: $searchText, focusRequest: searchFocusToken)
            ProcessListCard(
                store: store,
                groups: store.processGroups,
                metric: .memory,
                searchText: $searchText,
                onSelect: onSelectProcess
            )
            SystemFooterCard(info: store.systemInfo)

        case .network:
            NetworkInterfacePicker(
                interfaces: store.networkInterfaces,
                selection: Binding(
                    get: { store.selectedNetworkInterfaceID }, set: { store.selectedNetworkInterfaceID = $0 })
            )
            if store.selectedNetworkInterfaceID != nil {
                Text(
                    "Interface chart starts when selected. Totals are since monitoring began; a disconnected interface leaves a gap."
                )
                .font(Theme.captionFont).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            GraphCard(
                history: [],
                metric: .network,
                formatter: { ByteFormatter.formatRate($0) },
                secondaryColor: Theme.accentBlue,
                title: store.selectedNetworkInterfaceID == nil ? "All-interface traffic" : "Interface traffic",
                primaryLabel: "Download", secondaryLabel: "Upload",
                timedHistory: store.networkPageDownloadTimeline,
                secondaryTimedHistory: store.networkPageUploadTimeline
            )
            .id(store.selectedNetworkInterfaceID ?? "aggregate")
            NetworkStatsCard(store: store)
            NetworkInterfacesCard(
                interfaces: store.networkInterfaces,
                selection: Binding(
                    get: { store.selectedNetworkInterfaceID }, set: { store.selectedNetworkInterfaceID = $0 }),
                showsPicker: false
            )
            SystemFooterCard(info: store.systemInfo)

        case .disk:
            VolumePickerCard(
                volumes: store.volumes,
                selection: Binding(get: { store.selectedVolumeID }, set: { store.selectedVolumeID = $0 })
            )
            GraphCard(
                history: [], metric: .disk,
                formatter: { ByteFormatter.formatRate($0) }, height: 100,
                secondaryColor: Theme.accentViolet,
                title: "All-device disk activity", primaryLabel: "Read", secondaryLabel: "Write",
                timedHistory: store.diskReadTimeline,
                secondaryTimedHistory: store.diskWriteTimeline
            )
            DiskIOCard(store: store)
            SectionLabel(text: store.scanScope.isReadOnly ? "Folder inventory" : "Home-folder cleanup")
            ScanStatusBar(store: store)
            CleanupQueueCard(store: store, preferences: preferences)
            if store.scanScope.isReadOnly {
                FolderInventoryCard(store: store)
                    .id(store.diskScanRevision)
            } else {
                DiskCategoryListCard(store: store, onSelectItem: onSelectDiskItem)
            }

        case .power:
            if !store.power.hasBattery {
                NoBatteryCard(power: store.power)
            }
            // Power is sampled every few seconds, so hold the graph back
            // until there are enough points to read as a trend.
            if store.powerDrawHistory.count >= 5 {
                GraphCard(
                    history: [],
                    metric: .power,
                    formatter: { String(format: "%.1f W", $0) },
                    height: 110,
                    title: "Power draw",
                    timedHistory: store.powerDrawTimeline
                )
            }
            PowerDiagnosticsCard(power: store.power)
            PowerDrawCard(power: store.power)
            if store.power.hasBattery {
                BatteryHealthCard(power: store.power)
            }
            SystemFooterCard(info: store.systemInfo)
        }
    }
}
