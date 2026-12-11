import Darwin
import Foundation

/// Online-only ("dataless") files: placeholders that iCloud Drive, Dropbox or OneDrive keep
/// when "Optimize Mac Storage" or a similar setting moves the content to the cloud.
///
/// Reading one makes macOS download it first, and the read waits until the download is done,
/// however long that takes. A cleaner must never do that: it would stall the scan and fill the
/// disk it's meant to free. Such files use no local space anyway, so there's nothing to clean.
public enum CloudFiles {
    /// Makes reads of online-only files in this process fail at once instead of downloading.
    /// Process-wide and idempotent. Returns whether the policy is in effect.
    @discardableResult
    public static func preventDownloads() -> Bool {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
    }

    /// Whether downloads are currently blocked for this process.
    public static var downloadsPrevented: Bool {
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
            == IOPOL_MATERIALIZE_DATALESS_FILES_OFF
    }

    /// Whether `url` (a file or a folder whose listing hasn't been fetched) is online-only.
    /// Doesn't follow symlinks and never triggers a download.
    public static func isOnlineOnly(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return isOnlineOnly(flags: info.st_flags)
    }

    static func isOnlineOnly(flags: UInt32) -> Bool {
        flags & UInt32(SF_DATALESS) != 0
    }
}
