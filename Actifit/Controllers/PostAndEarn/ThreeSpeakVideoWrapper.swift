//
//  ThreeSpeakVideoWrapper.swift
//  Actifit
//
//  Created by Ali Jaber on 19/07/2024.
//

import SwiftUI

/// The videos screen for the report: its rows offer "Add".
struct ThreeSpeakVideoView: UIViewControllerRepresentable {
    let attached: String?
    let onAdd: (ThreeSpeakVideo) -> Void

    func makeUIViewController(context: Context) -> ThreeSpeakVideoViewController {
        return ThreeSpeakVideoViewController(attached: attached, onAdd: onAdd)
    }

    func updateUIViewController(_ vc: ThreeSpeakVideoViewController, context: Context) {}
}
