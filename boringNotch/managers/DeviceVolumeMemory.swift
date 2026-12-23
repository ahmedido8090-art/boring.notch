//
//  DeviceVolumeMemory.swift
//  boringNotch
//
//  Remembers the output volume per audio device (keyed by its CoreAudio UID,
//  which survives renames) and puts it back when that device becomes the
//  output again — so the AirPods don't blast at the speakers' level.
//

import Combine
import Defaults
import Foundation

@MainActor
final class DeviceVolumeMemory {
    static let shared = DeviceVolumeMemory()

    private var cancellables = Set<AnyCancellable>()
    private var started = false
    private var currentUID: String?
    /// Volume changes right after a device switch belong to the switch, not the user.
    private var ignoreChangesUntil = Date.distantPast

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let routes = AudioRouteManager.shared

        routes.$activeDeviceID
            .removeDuplicates()
            .sink { [weak self] _ in self?.outputChanged(routes.activeDevice) }
            .store(in: &cancellables)

        // The device list arrives after the id on launch; resolve the uid then.
        routes.$devices
            .sink { [weak self] _ in
                guard let self, self.currentUID == nil else { return }
                self.currentUID = routes.activeDevice?.uid
            }
            .store(in: &cancellables)

        VolumeManager.shared.$rawVolume
            .debounce(for: .seconds(0.8), scheduler: DispatchQueue.main)
            .sink { [weak self] volume in self?.remember(volume) }
            .store(in: &cancellables)
    }

    private func outputChanged(_ device: AudioOutputDevice?) {
        guard let device, !device.uid.isEmpty, device.uid != currentUID else { return }
        let hadPrevious = currentUID != nil
        currentUID = device.uid
        ignoreChangesUntil = Date().addingTimeInterval(2)
        guard hadPrevious, Defaults[.deviceRememberVolume], let saved = Defaults[.deviceVolumes][device.uid] else { return }
        Task { @MainActor in
            // Let the volume manager finish re-reading the new device first.
            try? await Task.sleep(for: .milliseconds(500))
            VolumeManager.shared.setAbsolute(Float(saved))
        }
    }

    private func remember(_ volume: Float) {
        guard Defaults[.deviceRememberVolume], Date() >= ignoreChangesUntil,
              let uid = currentUID, !uid.isEmpty else { return }
        var all = Defaults[.deviceVolumes]
        guard all[uid] != Double(volume) else { return }
        all[uid] = Double(volume)
        Defaults[.deviceVolumes] = all
    }
}
