// Modules that Apple's SDK provides implicitly but Linux keeps separate.
// Re-exporting them here keeps platform imports out of the shared files.
@_exported import Foundation
#if canImport(FoundationNetworking)
@_exported import FoundationNetworking
#endif
