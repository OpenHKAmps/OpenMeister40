import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Flutter already registers the root LICENSE and package notices. These
/// additional MIT notices live outside the package root. Keep their original
/// text intact and identify each source separately on the license page.
void registerProjectLicenses() {
  LicenseRegistry.addLicense(() async* {
    const notices = {
      'Storage adapters': 'lib/storage/LICENSE',
      'HughAndKettle (capture fixtures)': 'docs/capture-notice.txt',
    };
    for (final notice in notices.entries) {
      yield LicenseEntryWithLineBreaks([
        notice.key,
      ], await rootBundle.loadString(notice.value));
    }
  });
}
