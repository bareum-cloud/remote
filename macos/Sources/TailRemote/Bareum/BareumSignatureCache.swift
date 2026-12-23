import Darwin
import os

enum BareumSignatureCache {
    private struct FileIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let changedSeconds: Int
        let changedNanoseconds: Int

        init?(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    private static let results = OSAllocatedUnfairLock(initialState: [String: (FileIdentity, Bool)]())

    static func validate(at path: String, verify: (String) -> Bool) -> Bool {
        results.withLock { results in
            guard let identity = FileIdentity(path) else { return false }
            if let cached = results[path], cached.0 == identity { return cached.1 }
            let valid = verify(path)
            guard FileIdentity(path) == identity else { return false }
            results[path] = (identity, valid)
            return valid
        }
    }
}
