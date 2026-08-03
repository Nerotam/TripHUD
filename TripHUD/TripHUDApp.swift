//
//  TripHUDApp.swift
//  TripHUD
//
//  Created by Nerotam on 2026/4/4.
//

import SwiftUI
import AppKit

@main
struct TripHUDApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .background(WindowConfigurator())
        }
        .defaultSize(width: 1280, height: 800)
    }
}

/// 保持工作区为 16:10，并阻止工具栏被压缩到不可读尺寸。
private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        configureWindow(ownedBy: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        configureWindow(ownedBy: nsView)
    }

    private func configureWindow(ownedBy view: NSView) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.contentAspectRatio = NSSize(width: 16, height: 10)
            window.contentMinSize = NSSize(width: 1_200, height: 750)
        }
    }
}
