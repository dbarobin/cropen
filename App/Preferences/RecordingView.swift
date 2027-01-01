import AVFoundation
import CropenCore
import SwiftUI

struct RecordingView: View {
    let model: AppModel
    @Bindable var preferences: Preferences

    var body: some View {
        SettingsPage {
            SettingsGroup(title: tr("recording.video")) {
                SettingsRow(title: tr("recording.format")) {
                    SegmentedControl(items: [(.mp4, "MP4"), (.gif, "GIF")], selection: preferences.recordingFormat) { preferences.recordingFormat = $0 }
                }
                SettingsLine()
                SettingsRow(title: tr("recording.fps")) {
                    SegmentedControl(items: [24, 30, 60].map { ($0, "\($0)") }, selection: preferences.recordingFPS) { preferences.recordingFPS = $0 }
                }
                SettingsLine()
                SettingsToggle(title: tr("recording.1x"), caption: tr("recording.1x.caption"), isOn: $preferences.recordsAt1x)
            }
            SettingsGroup(title: tr("recording.gif")) {
                SettingsRow(title: tr("recording.fps")) {
                    SegmentedControl(items: [10, 15, 20, 30].map { ($0, "\($0)") }, selection: preferences.gifFPS) { preferences.gifFPS = $0 }
                }
                SettingsLine()
                SettingsRow(title: tr("recording.gifWidth"), caption: tr("recording.gifWidth.caption")) {
                    Picker(tr("recording.gifWidth"), selection: $preferences.gifWidth) {
                        ForEach([480, 640, 960, 1280], id: \.self) { Text(verbatim: "\($0) px").tag($0) }
                        Text(tr("recording.gifWidth.original")).tag(0)
                    }
                }
            }
            SettingsGroup(title: tr("recording.sound")) {
                SettingsToggle(title: tr("record.systemAudio"), isOn: $preferences.recordsSystemAudio)
                SettingsLine()
                device(.audio, "record.microphone", isOn: $preferences.recordsMicrophone, id: $preferences.microphoneID)
                SettingsLine()
                device(.video, "record.camera", isOn: $preferences.recordsCamera, id: $preferences.cameraID)
            }
            SettingsGroup(title: tr("recording.show")) {
                SettingsToggle(title: tr("recording.cursor"), isOn: $preferences.recordsCursor)
                SettingsLine()
                SettingsToggle(title: tr("record.clicks"), isOn: $preferences.highlightsClicks)
                SettingsLine()
                SettingsRow(title: tr("record.keys"), caption: tr("recording.keys.caption")) {
                    SegmentedControl(items: KeyDisplay.allCases.map { ($0, tr("keys.\($0.rawValue)")) }, selection: preferences.keyDisplay) { display in
                        model.permissions.refresh()
                        if display != .off, !model.permissions.accessibility { return model.permissions.requestAccessibility() }
                        preferences.keyDisplay = display
                    }
                }
                SettingsLine()
                SettingsToggle(title: tr("recording.desktop"), isOn: $preferences.hidesDesktopIcons)
            }
            SettingsGroup(title: tr("recording.control")) {
                SettingsRow(title: tr("recording.countdown")) {
                    SegmentedControl(items: [(0, tr("recording.countdown.off"))] + [3, 5, 10].map { ($0, tr("unit.seconds", $0)) }, selection: preferences.recordingCountdown) { preferences.recordingCountdown = $0 }
                }
                SettingsLine()
                SettingsToggle(title: tr("recording.dim"), isOn: $preferences.dimsWhileRecording)
                SettingsLine()
                SettingsToggle(title: tr("recording.controls"), caption: tr("recording.controls.caption"), isOn: $preferences.showsRecordingControls)
                SettingsLine()
                SettingsToggle(title: tr("recording.remember"), caption: tr("recording.remember.caption"), isOn: $preferences.remembersRecordingArea)
            }
            SettingsGroup(title: tr("recording.after")) {
                HStack(spacing: 6) {
                    ForEach(AfterRecording.allCases, id: \.self) { action in
                        let isOn = preferences.afterRecording.contains(action)
                        Button { preferences.toggle(action) } label: {
                            Label(tr(action == .edit ? "after.editVideo" : "after.\(action.rawValue)"), systemImage: isOn ? "checkmark" : "plus")
                        }
                        .buttonStyle(CropenButtonStyle(kind: isOn ? .soft : .normal))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .buttonStyle(CropenButtonStyle())
    }

    /// A switch that asks for access first, with a choice when there is more than one device.
    private func device(_ media: AVMediaType, _ key: String, isOn: Binding<Bool>, id: Binding<String>) -> some View {
        let devices = isOn.wrappedValue ? Self.devices(media) : []
        return SettingsRow(title: tr(key)) {
            HStack(spacing: 12) {
                if devices.count > 1 {
                    Picker(tr(key), selection: id) {
                        Text(tr("recording.device.default")).tag("")
                        ForEach(devices, id: \.uniqueID) { Text(verbatim: $0.localizedName).tag($0.uniqueID) }
                    }
                    .frame(maxWidth: 220)
                }
                Toggle(tr(key), isOn: Binding(get: { isOn.wrappedValue }, set: { on in
                    guard on else { isOn.wrappedValue = false; return }
                    Task { if await model.permissions.allow(media) { isOn.wrappedValue = true } }
                }))
                .toggleStyle(SwitchStyle())
            }
        }
    }

    private static func devices(_ media: AVMediaType) -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: media == .audio ? [.microphone] : [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: media, position: .unspecified).devices
    }
}
