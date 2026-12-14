#import "TopViewImage.h"

// macOS ships libarchive. The SDK omits its headers.
struct archive;
struct archive_entry;
extern struct archive *archive_read_new(void);
extern int archive_read_support_format_zip(struct archive *);
extern int archive_read_open_memory(struct archive *, const void *, size_t);
extern int archive_read_next_header(struct archive *, struct archive_entry **);
extern const char *archive_entry_pathname(struct archive_entry *);
extern int64_t archive_entry_size(struct archive_entry *);
extern ssize_t archive_read_data(struct archive *, void *, size_t);
extern int archive_read_free(struct archive *);

NSDictionary<NSString *, NSData *> *MGTopViewComponents(NSData *packageData, NSSet<NSString *> *names) {
    struct archive *archiveHandle = archive_read_new();
    if (!archiveHandle) return nil;
    NSMutableDictionary *components = [NSMutableDictionary dictionary];
    NSUInteger layerBytes = 0;
    if (archive_read_support_format_zip(archiveHandle) == 0 &&
        archive_read_open_memory(archiveHandle, packageData.bytes, packageData.length) == 0) {
        struct archive_entry *entry;
        for (int i = 0; i < 512 && archive_read_next_header(archiveHandle, &entry) == 0; i++) {
            const char *path = archive_entry_pathname(entry);
            if (!path) continue;
            NSString *name = [NSString stringWithUTF8String:path].lastPathComponent.stringByDeletingPathExtension.lowercaseString;
            NSString *key = nil;
            for (NSString *candidate in names) {
                if ([name isEqualToString:candidate] || [name hasSuffix:[@"_" stringByAppendingString:candidate]]) {
                    key = candidate;
                    break;
                }
            }
            if (!key || components[key]) continue;
            int64_t length = archive_entry_size(entry);
            BOOL base = [key isEqualToString:@"car"];
            if (length <= 0 || length > 16 * 1024 * 1024 || (!base && layerBytes + length > 32 * 1024 * 1024)) continue;
            NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)length];
            NSUInteger bytesRead = 0;
            while (bytesRead < data.length) {
                ssize_t n = archive_read_data(archiveHandle, (uint8_t *)data.mutableBytes + bytesRead, data.length - bytesRead);
                if (n <= 0) break;
                bytesRead += n;
            }
            if (bytesRead == data.length) {
                components[key] = data;
                if (!base) layerBytes += bytesRead;
            }
        }
    }
    archive_read_free(archiveHandle);
    return components[@"car"] ? components : nil;
}
