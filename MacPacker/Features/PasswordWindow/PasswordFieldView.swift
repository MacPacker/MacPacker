//
//  PasswordField.swift
//  MacPacker
//
//  Created by Stephan Arenswald on 26.03.26.
//

import ArchiveUI
import SwiftUI

struct PasswordFieldView: View {
    @Binding var password: String
    var onSubmit: () -> Void = {}
    @State private var isRevealed = false

    var body: some View {
        HStack {
            // not SwiftUI's fields: they leave input methods on (#447)
            SecureTextField(String(localized: .commonPassword), text: $password, isRevealed: isRevealed,
                            bezelStyle: .roundedBezel, onSubmit: onSubmit)
                .accessibilityIdentifier("password.field")

            PasswordRevealButton(isRevealed: $isRevealed)
                .accessibilityIdentifier("password.reveal")
        }
    }
}

/// The eye that shows a password as typed, and hides it again.
struct PasswordRevealButton: View {
    @Binding var isRevealed: Bool

    var body: some View {
        Button {
            isRevealed.toggle()
        } label: {
            Image(systemName: isRevealed ? "eye.slash" : "eye")
        }
        .buttonStyle(.plain)
    }
}
