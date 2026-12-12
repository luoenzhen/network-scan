//
//  MainTabView.swift
//  NetScan
//
//  Root navigation tab bar linking Dashboard, Devices, Health, Tools, and Share.
//

import SwiftUI
import Combine

@MainActor
public struct MainTabView: View {
    @StateObject private var dashboardVM = DashboardViewModel()
    @StateObject private var deviceListVM = DeviceListViewModel()
    @StateObject private var health = HealthMonitor()
    @ObservedObject private var shortcuts = ShortcutRouter.shared
    @State private var selectedTab = 0
    @Environment(\.scenePhase) private var scenePhase
    
    public init() {}
    
    public var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView(viewModel: dashboardVM, deviceListVM: deviceListVM, selectedTab: $selectedTab)
                .tabItem {
                    Label("Dashboard", systemImage: "speedometer")
                }
                .tag(0)
            
            DeviceListView(viewModel: deviceListVM)
                .tabItem {
                    Label("Devices", systemImage: "network")
                }
                .tag(1)
            
            HealthView(devices: deviceListVM)
                .tabItem {
                    Label("Health", systemImage: "heart.text.square")
                }
                .tag(2)
            
            NetworkToolsView()
                .tabItem {
                    Label("Tools", systemImage: "wrench.and.screwdriver")
                }
                .tag(3)
            
            ShareHub()
                .tabItem {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .tag(4)
        }
        .environmentObject(health)
        .onReceive(deviceListVM.$history.dropFirst()) { health.observe($0.first) }
        .accentColor(.blue)
        .onChange(of: scenePhase) { phase in
            health.phase(phase == .active)
            if phase == .background {
                deviceListVM.stopScan()
                deviceListVM.pauseWatch()
            } else if phase == .active {
                deviceListVM.resumeWatch()
                handleShortcut(shortcuts.pendingAction)
            }
        }
        .onReceive(shortcuts.$pendingAction) { handleShortcut($0) }
        .onAppear { deviceListVM.resumeWatch() }
    }

    private func handleShortcut(_ action: ShortcutAction?) {
        guard let action = action else { return }
        shortcuts.pendingAction = nil
        switch action {
        case .scanNetwork:
            selectedTab = 1
            if !deviceListVM.isScanning { deviceListVM.startScan() }
        }
    }
}
