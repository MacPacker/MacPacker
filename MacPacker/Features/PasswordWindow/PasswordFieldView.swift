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
            Group {
                if isRevealed {
                    TextField(String(localized: .commonPassword), text: $password)
                        .onSubmit(onSubmit)
                } else {
                    // not SwiftUI's SecureField: it leaves input methods on (#447)
                    SecureTextField(String(localized: .commonPassword), text: $password,
                                    bezelStyle: .roundedBezel, onSubmit: onSubmit)
                }
            }
            .textFieldStyle(.roundedBorder)

            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.plain)
        }
    }
}
