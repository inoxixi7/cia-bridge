import Cocoa
import Darwin
import FlutterMacOS
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private var nativeChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // Match the Windows runner's default client size (windows/runner/main.cpp).
    self.setContentSize(NSSize(width: 1180, height: 780))
    self.contentMinSize = NSSize(width: 360, height: 520)
    self.title = "CIA Bridge"
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Same contract as windows/runner/flutter_window.cpp.
    let channel = FlutterMethodChannel(
      name: "cia_bridge/native",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "pickFiles":
        self?.pickFiles(result: result)
      case "listNeighbors":
        result(listIpv4Neighbors())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    nativeChannel = channel

    super.awakeFromNib()
  }

  // MARK: - pickFiles

  private static let shareExtensions = ["cia", "tik", "cetk", "3dsx", "zip"]
  private var openPanel: NSOpenPanel?

  private func pickFiles(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.resolvesAliases = true
    panel.message = "Select installation files or a LayeredFS patch ZIP"

    // Mirror the Windows filters: "Nintendo 3DS files" (default) and
    // "All files".
    let shareTypes = Self.shareExtensions.compactMap {
      UTType(filenameExtension: $0)
    }
    panel.allowedContentTypes = shareTypes
    let filter = NSPopUpButton(frame: .zero, pullsDown: false)
    filter.addItems(withTitles: [
      "Nintendo 3DS files (\(Self.shareExtensions.map { "*.\($0)" }.joined(separator: ";")))",
      "All files",
    ])
    filter.target = self
    filter.action = #selector(fileFilterChanged(_:))
    filter.sizeToFit()
    let accessory = NSView(
      frame: NSRect(x: 0, y: 0, width: filter.frame.width + 24, height: filter.frame.height + 16))
    filter.setFrameOrigin(NSPoint(x: 12, y: 8))
    accessory.addSubview(filter)
    panel.accessoryView = accessory
    panel.isAccessoryViewDisclosed = true
    openPanel = panel

    panel.beginSheetModal(for: self) { [weak self] response in
      self?.openPanel = nil
      guard response == .OK else {
        result([])
        return
      }
      var files: [[String: Any]] = []
      for url in panel.urls {
        let path = url.path
        guard
          let attributes = try? FileManager.default.attributesOfItem(atPath: path),
          (attributes[.type] as? FileAttributeType) == .typeRegular,
          let size = (attributes[.size] as? NSNumber)?.int64Value
        else { continue }
        files.append([
          "path": path,
          "name": url.lastPathComponent,
          "size": size,
        ])
      }
      result(files)
    }
  }

  @objc private func fileFilterChanged(_ sender: NSPopUpButton) {
    guard let panel = openPanel else { return }
    if sender.indexOfSelectedItem == 0 {
      panel.allowedContentTypes = Self.shareExtensions.compactMap {
        UTType(filenameExtension: $0)
      }
    } else {
      panel.allowedContentTypes = []
    }
  }
}

// MARK: - listNeighbors

/// Reads the IPv4 ARP cache from the routing table, as `arp -an` does.
/// Returns `[{ip: "a.b.c.d", mac: "XX:XX:XX:XX:XX:XX"}]`, complete entries
/// only. Each MAC octet is zero-padded and upper-case: `isNintendoMac` in
/// lib/core/device_discovery.dart compares the first six hex digits.
private func listIpv4Neighbors() -> [[String: String]] {
  var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_LLINFO]
  var length = 0
  guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else {
    return []
  }
  // The table can grow between the two calls.
  length += length / 4
  var buffer = [UInt8](repeating: 0, count: length)
  guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else {
    return []
  }

  var neighbors: [[String: String]] = []
  let headerSize = MemoryLayout<rt_msghdr>.size
  buffer.withUnsafeBytes { raw in
    var offset = 0
    while offset + headerSize <= length {
      let message = raw.loadUnaligned(fromByteOffset: offset, as: rt_msghdr.self)
      let messageLength = Int(message.rtm_msglen)
      guard messageLength > 0, offset + messageLength <= length else { break }
      defer { offset += messageLength }
      guard message.rtm_version == RTM_VERSION else { continue }

      // sockaddr_inarp: sin_len, sin_family, sin_port, sin_addr...
      let sinStart = offset + headerSize
      let sinLength = Int(raw[sinStart])
      guard sinStart + 8 <= offset + messageLength,
        raw[sinStart + 1] == UInt8(AF_INET)
      else { continue }
      let ip = (4..<8).map { String(raw[sinStart + $0]) }.joined(separator: ".")

      // sockaddr_dl follows, aligned to 4 bytes (ROUNDUP in arp.c).
      let rounded = sinLength > 0 ? 1 + ((sinLength - 1) | 3) : 4
      let dlStart = sinStart + rounded
      guard dlStart + 8 <= offset + messageLength,
        raw[dlStart + 1] == UInt8(AF_LINK)
      else { continue }
      let nameLength = Int(raw[dlStart + 5])
      let addressLength = Int(raw[dlStart + 6])
      let macStart = dlStart + 8 + nameLength
      guard addressLength == 6, macStart + 6 <= offset + messageLength else { continue }
      let mac = (0..<6).map { String(format: "%02X", raw[macStart + $0]) }
        .joined(separator: ":")
      neighbors.append(["ip": ip, "mac": mac])
    }
  }
  return neighbors
}
