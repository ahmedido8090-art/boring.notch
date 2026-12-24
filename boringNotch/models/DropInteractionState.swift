//
//  DropInteractionState.swift
//  boringNotch
//

import Observation

@Observable
final class DropInteractionState {
    var dragDetectorTargeting = false
    var generalDropTargeting = false
    var dropZoneTargeting = false
    var copyPathTargeting = false
    var pcTargeting = false
    /// The copy-path zone has files and is showing its actions, so it takes over the shelf panel.
    var copyPathExpanded = false
    var dropEvent = false

    var anyDropZoneTargeting: Bool {
        dragDetectorTargeting || generalDropTargeting || dropZoneTargeting || copyPathTargeting || pcTargeting
    }
}
