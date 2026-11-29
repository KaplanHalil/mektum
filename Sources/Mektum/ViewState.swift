import SwiftUI

/// macOS 27 SDK'sında `@State` bir makroya dönüştü ve makro eklentisi yalnızca
/// Xcode ile geliyor. Command Line Tools ile de derlenebilmek için doğrudan
/// property wrapper türünü kullanıyoruz.
typealias ViewState = SwiftUI.State
