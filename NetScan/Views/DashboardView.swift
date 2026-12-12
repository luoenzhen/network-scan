//
//  DashboardView.swift
//  NetScan
//
//  Overview screen displaying Wi-Fi metrics, gateway info, throughput meters, and quick actions.
//

import SwiftUI

public struct DashboardView: View {
    @ObservedObject var viewModel: DashboardViewModel
    @ObservedObject var deviceListVM: DeviceListViewModel
    @Binding var selectedTab: Int
    
    @EnvironmentObject private var health: HealthMonitor
    
    public init(viewModel: DashboardViewModel, deviceListVM: DeviceListViewModel, selectedTab: Binding<Int> = .constant(0)) {
        self.viewModel = viewModel
        self.deviceListVM = deviceListVM
        self._selectedTab = selectedTab
    }
    
    private var statusIcon: String {
        if viewModel.networkInfo.isLAN {
            return "wifi"
        } else if viewModel.networkInfo.isConnected {
            return "antenna.radiowaves.left.and.right"
        } else {
            return "wifi.slash"
        }
    }
    
    @Environment(\.dynamicTypeSize) private var typeSize

    private var connection: some View {
        let info = viewModel.networkInfo
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: statusIcon)
                    .font(.title2.weight(.semibold))
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(info.isConnected ? info.interfaceType : "Offline")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    Text(info.isConnected ? info.ssid : "No connection")
                        .font(.title3.bold()).textSelection(.enabled)
                }
                Spacer()
            }
            if info.isConnected {
                DisclosureGroup {
                        // Interface Specs Grid
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 140))], spacing: 12) {
                            if viewModel.networkInfo.isLAN {
                                metricItem(label: "IP Address", value: viewModel.networkInfo.ipAddress, icon: "iphone")
                                metricItem(label: "Subnet Mask", value: viewModel.networkInfo.subnetMask, icon: "square.grid.3x3")
                                metricItem(label: "Default Gateway", value: viewModel.networkInfo.gatewayIP, icon: "wifi.router")
                                metricItem(label: "Broadcast IP", value: viewModel.networkInfo.broadcastIP, icon: "antenna.radiowaves.left.and.right")
                            } else if viewModel.networkInfo.isConnected {
                                metricItem(label: "Cellular IP", value: viewModel.networkInfo.ipAddress, icon: "iphone")
                                metricItem(label: "Network Mode", value: "Mobile WAN (4G/5G)", icon: "antenna.radiowaves.left.and.right")
                                metricItem(label: "Local Subnet", value: "None (Cellular)", icon: "network.slash")
                                metricItem(label: "LAN Status", value: "No Wi-Fi Connected", icon: "wifi.exclamationmark")
                            }
                        }.padding(.vertical, 10)
                } label: {
                    Text("Connection details").font(.subheadline.bold())
                }.tint(.white)
            }
        }
        .foregroundColor(.white)
        .padding(18)
        .background(LinearGradient(colors: [Color(red: 0.06, green: 0.15, blue: 0.30),
                                            Color(red: 0.02, green: 0.37, blue: 0.41)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    private func tile(_ title: String, _ subtitle: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: symbol).font(.title3).foregroundColor(color)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(.secondary)
            }.padding(.bottom, 4)
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundColor(.secondary)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }

    private var diagnostics: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            Text("Diagnostics").font(.title2.bold())
            layout {
                NavigationLink { PathAnalysis() } label: {
                    tile("Network analysis", "Bottlenecks, DNS & VPN", "waveform.path.ecg", .blue)
                }.accessibilityIdentifier("dashboard-analysis")
                NavigationLink { PathAnalysis(planFirst: true) } label: {
                    tile("NBN speed", "Plan & congestion", "speedometer", .indigo)
                }.accessibilityIdentifier("dashboard-nbn")
            }.fixedSize(horizontal: false, vertical: true)
            layout {
                NavigationLink { MeshWalk() } label: {
                    tile("Mesh walk", "Test Wi-Fi by room", "figure.walk", .teal)
                }
                NavigationLink { RouterAnalysis() } label: {
                    tile("Router data", "Settings & reports", "wifi.router", .orange)
                }
            }.fixedSize(horizontal: false, vertical: true)
        }.buttonStyle(.plain)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    connection
                    diagnostics
                    Button { selectedTab = 2 } label: {
                        HealthCard(sample: health.rows.last { $0.profile == HealthMonitor.profile(viewModel.networkInfo) })
                            .padding().background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain)
                    // Discovered Devices Quick Summary Card
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Local Network Devices")
                                    .font(.headline)
                                if viewModel.networkInfo.isLAN {
                                    Text("\(deviceListVM.devices.count) devices found on \(viewModel.networkInfo.subnetDescription)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                } else {
                                    Text("No LAN active — connected to Cellular")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            
                            if viewModel.networkInfo.isLAN {
                                Button(action: {
                                    selectedTab = 1
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                        deviceListVM.startScan()
                                    }
                                }) {
                                    HStack(spacing: 6) {
                                        if deviceListVM.isScanning {
                                            ProgressView()
                                                .progressViewStyle(CircularProgressViewStyle())
                                                .scaleEffect(0.8)
                                        } else {
                                            Image(systemName: "arrow.clockwise")
                                        }
                                        Text(deviceListVM.isScanning ? "Scanning..." : "Scan Now")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(20)
                                }
                                .disabled(deviceListVM.isScanning)
                            } else {
                                HStack(spacing: 6) {
                                    Image(systemName: "wifi.slash")
                                    Text("Wi-Fi Required")
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color(.tertiarySystemFill))
                                .foregroundColor(.secondary)
                                .cornerRadius(20)
                            }
                        }
                        
                        if !viewModel.networkInfo.isLAN {
                            HStack(spacing: 12) {
                                Image(systemName: "info.circle")
                                    .font(.title3)
                                    .foregroundColor(.orange)
                                Text("Local network scanning requires a Wi-Fi or Ethernet connection. Connect to Wi-Fi to discover LAN devices.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        } else if deviceListVM.isScanning {
                            VStack(spacing: 6) {
                                ProgressView(value: deviceListVM.scanProgress, total: 1.0)
                                    .tint(.blue)
                                HStack {
                                    Text("Probing subnet hosts...")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Text("\(Int(deviceListVM.scanProgress * 100))%")
                                        .font(.caption2)
                                        .fontWeight(.bold)
                                        .foregroundColor(.blue)
                                }
                            }
                            .transition(.opacity)
                        } else if deviceListVM.devices.isEmpty {
                            HStack(spacing: 10) {
                                Image(systemName: "network")
                                    .font(.title3)
                                    .foregroundColor(.blue)
                                Text("No devices discovered yet. Tap 'Scan Now' to scan the local network.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        } else {
                            // Mini preview of first 3 active devices
                            VStack(spacing: 8) {
                                ForEach(Array(deviceListVM.devices.prefix(3)), id: \.id) { dev in
                                    Button(action: {
                                        selectedTab = 1
                                    }) {
                                        HStack {
                                            Image(systemName: dev.deviceType.iconName)
                                                .foregroundColor(.blue)
                                                .frame(width: 24)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(dev.displayName)
                                                    .font(.subheadline)
                                                    .fontWeight(.semibold)
                                                    .lineLimit(1)
                                                    .foregroundColor(.primary)
                                                Text(dev.ipAddress)
                                                    .font(.caption2)
                                                    .foregroundColor(.secondary)
                                            }
                                            Spacer()
                                            VStack(alignment: .trailing, spacing: 2) {
                                                Text("↓ \(dev.formattedDownload)")
                                                    .font(.caption)
                                                    .fontWeight(.medium)
                                                    .foregroundColor(.green)
                                                Text("↑ \(dev.formattedUpload)")
                                                    .font(.caption2)
                                                    .foregroundColor(.blue)
                                            }
                                        }
                                        .padding(.vertical, 4)
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .cornerRadius(18)
                    // Live Traffic Speeds (Upload / Download in KB/s)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Live traffic")
                                .font(.headline)
                            Spacer()
                            Text("Updated every 1s")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        
                        NetworkSpeedGaugeView(
                            uploadKbps: viewModel.uploadSpeedKbps,
                            downloadKbps: viewModel.downloadSpeedKbps
                        )
                    }
                    
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("NetScan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: {
                        viewModel.refreshInterface()
                    }) {
                        Image(systemName: "arrow.clockwise").accessibilityLabel("Refresh connection")
                    }
                }
            }
        }
    }
    
    private func metricItem(label: String, value: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundColor(.white.opacity(0.85))
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.85))
                Text(value)
                    .font(.caption)
                    .fontWeight(.bold)
                    .textSelection(.enabled)
                    .minimumScaleFactor(0.8)
            }
            Spacer()
        }
    }
}
