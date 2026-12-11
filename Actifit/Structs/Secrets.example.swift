//
//  Secrets.example.swift
//  Actifit
//
//  TEMPLATE for credentials. Copy this file to `Secrets.swift` (same folder)
//  and replace the placeholder values with the real ones. `Secrets.swift` is
//  gitignored so real credentials are never committed.
//
//  In Xcode, `Secrets.swift` is already referenced by the target, so once you
//  create it the project will build. This template file is NOT compiled.
//

import Foundation

enum Secrets {
    /// Microsoft App Center app secret.
    static let appCenterSecret = "YOUR_APP_CENTER_SECRET"

    /// DeepL API auth key (sent as the value after "DeepL-Auth-Key ").
    static let deepLAuthKey = "YOUR_DEEPL_AUTH_KEY"

    /// Authorization token for usermedia.actifit.io image uploads.
    static let imageUploadToken = "YOUR_IMAGE_UPLOAD_TOKEN"

    /// Google Gemini API key (AI workout plans), the same key as Android's gemini.api.key.
    static let geminiApiKey = "YOUR_GEMINI_API_KEY"

    /// The report-post app check, the same pair as Android's sec_param / sec_param_val
    /// (unofficial_strings.xml): sent as one extra field of the report request.
    static let reportCheckKey = "YOUR_REPORT_CHECK_KEY"
    static let reportCheckValue = "YOUR_REPORT_CHECK_VALUE"
}
