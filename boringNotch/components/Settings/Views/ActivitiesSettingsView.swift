//
//  ActivitiesSettingsView.swift
//  boringNotch
//
//  Track toast, download progress and drop-zone settings in one place.
//

import Defaults
import SwiftUI

struct ActivitiesSettingsView: View {
    @Default(.trackChangeToast) private var toast
    @Default(.trackChangeToastDuration) private var toastDuration
    @Default(.downloadActivity) private var downloads

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .trackChangeToast) { Text("Song-change toast") }
                HStack {
                    Text("Show for")
                    Slider(value: $toastDuration, in: 2...8, step: 1)
                    Text("\(Int(toastDuration))s").monospacedDigit().frame(width: 30, alignment: .trailing)
                }
                .disabled(!toast)
                Button("Preview") { CustomBannerActions.previewTrackToast() }
                    .disabled(!toast)
            } header: {
                Text("Music")
            } footer: {
                HelpText("When a new song starts, its artwork drops out of the notch with the title, then folds back in. Replaces the small peek.")
            }

            Section {
                Defaults.Toggle(key: .downloadActivity) { Text("Show transfers in the notch") }
                Group {
                    Defaults.Toggle(key: .downloadWatchBrowsers) { Text("Browser downloads") }
                    Defaults.Toggle(key: .downloadWatchFinder) { Text("Finder copies") }
                    Defaults.Toggle(key: .downloadWatchAirDrop) { Text("AirDrop receives") }
                    Defaults.Toggle(key: .downloadWatchUploads) { Text("Uploads (iCloud Drive…)") }
                    Defaults.Toggle(key: .downloadWatchTimeMachine) { Text("Time Machine backups") }
                    Defaults.Toggle(key: .downloadAutoShelf) { Text("Put finished downloads on the shelf") }
                    Defaults.Toggle(key: .downloadAutoSort) {
                        SettingLabel("Sort finished downloads into folders", info: "Moves each finished browser download out of Downloads into Images, Documents, Archives, Installers, Video, Audio or Other. Only files sitting directly in Downloads are touched. Off unless you turn it on.")
                    }
                }
                .disabled(!downloads)
                Button("Preview") { DownloadWatcher.shared.runDemo() }
                    .disabled(!downloads)
            } header: {
                Text("Transfers")
            } footer: {
                HelpText("A ring around the right side of the notch fills as a file downloads, copies, uploads or arrives by AirDrop; a check shows when it's done. The shelf's Downloads tab shows speed, time left, a cancel button (where the app allows it) and the finished file to drag out, reveal, move, compress or AirDrop. Xcode builds and other apps' uploads (Dropbox…) don't publish progress macOS can read, so they can't be shown. Finder copies depend on the copy publishing its progress to macOS, so very quick ones may not show.")
            }

            Section {
                Defaults.Toggle(key: .dropZoneCopyPath) { Text("“Copy path” drop zone") }
            } header: {
                Text("Dragging files to the notch")
            } footer: {
                HelpText("Drag a file toward the notch and it opens to the shelf: drop on the share target to AirDrop, on the shelf to keep it, or on “Copy path” to copy its full path.")
            }

            Section {
                Button("Show feature tour") {
                    NotificationCenter.default.post(name: .showFeatureTour, object: nil)
                }
            } header: {
                Text("Tour")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Activities")
    }
}
