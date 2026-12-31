/// Public catalogue metadata only. No manufacturer presets are bundled.
library;

import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'codec.dart';

/// This exact community file matches the installed GM40Remote 1.1.1
/// tables for slots 1–90. See tool/verify_factory_reference.dart.
/// The other 38 slots and any given amplifier remain unverified.
const communityFactoryHash =
    '907bd74ca35f60227fe6cce3dbb0477397a4959b39dd10993452afdb22fbde34';

/// A specific manufacturer-published file, pinned by size and SHA-256.
final class ArtistBank {
  const ArtistBank(
    this.name,
    this.path,
    this.digest,
    this.namedCount,
    this.length,
  );
  final String name;
  final String path;
  final String digest;
  final int namedCount;
  final int length;

  Uri get url =>
      Uri.https('hughes-and-kettner.com', '/wp-content/uploads/$path');

  /// Same validation applies to downloads and picker fallback. Reject HTML
  /// responses, changed banks and accidentally selected files before decoding.
  Gm40Library verify(List<int> bytes) {
    if (bytes.length != length || sha256.convert(bytes).toString() != digest) {
      throw const FormatException(
        'File does not match this catalogue entry. Check the file or use ordinary Import for a different version.',
      );
    }
    return Gm40Library.decode(bytes);
  }

  /// Stream with a strict per-file cap. The caller owns the client and can
  /// cancel the operation by closing it before leaving the catalogue.
  Future<Gm40Library> download(
    http.Client client,
    void Function(double) progress,
  ) async {
    final request = http.Request('GET', url)..followRedirects = false;
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw FormatException('Download failed (HTTP ${response.statusCode}).');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 15),
    )) {
      if (bytes.length + chunk.length > length) {
        throw const FormatException('File exceeds the published size.');
      }
      bytes.add(chunk);
      progress(bytes.length / length);
    }
    return verify(bytes.takeBytes());
  }
}

// Pinned companion manifest in tool/gm40_sources.txt. Verify against that
// independent fixture when updating names, counts, lengths or links.
const artistBanks = [
  ArtistBank(
    'Grave Digger',
    '2023/12/GraveDiggerGM40.gm40memory',
    'ff66911aea8aa36e5af636087bae61395353a39020868ef42931d5899ec83af2',
    16,
    27890,
  ),
  ArtistBank(
    'Guido den Hoed',
    '2023/12/GuidodenHoedGM40.gm40memory',
    '7aace12065bff7ef0a222cc77af6864db6521d9b424469a744ae253809b568c2',
    5,
    27299,
  ),
  ArtistBank(
    'Jack Fliegler',
    '2023/12/JackFlieglerGM40.gm40memory',
    'b03ee059d6ff67fe297d8fc2d39e2f4d2f9e4ede919149d9ed0c2e1128f92fc6',
    4,
    27159,
  ),
  ArtistBank(
    'Jay Leonard J',
    '2023/12/JayLeonardJGM40.gm40memory',
    '33b7962bd7b3150c0d73b65ee28d62a3aedcd273d9ea2a0e3d10c0647a9d3479',
    10,
    27488,
  ),
  ArtistBank(
    'John Browne',
    '2023/12/JohnBrowneGM40.gm40memory',
    '97a371710399a602ca21eaf657481412f6e500bd583e54bf425094811fdae0da',
    6,
    27202,
  ),
  ArtistBank(
    'Joss Allen',
    '2023/11/preset_download_joss_allen_gm40.gm40memory',
    'ca93cac72a006a8955acb2d97f7a0e37ab00b23a09e4c7eb43a8bf87030d10ed',
    4,
    27170,
  ),
  ArtistBank(
    'Kfir Ochaion',
    '2023/12/KfirOchaionGM40.gm40memory',
    'ecd8f3cc7579e74faef4d47c3c9a1a421ed159d4a64a80dd5c96bfd4ee9a82f9',
    10,
    27499,
  ),
  ArtistBank(
    'Loic Phenomy',
    '2023/12/Loic-Phenomy-GM40-3.gm40memory',
    '0ce1f9247a421119e1d48dbe6add056ad915dddb5a63953c0d7618fc4365c39e',
    0,
    27016,
  ),
  ArtistBank(
    'Michael Wagner',
    '2023/12/MichaelWagnerGM40.gm40memory',
    'b1666d1c5f32870ace8b290b1534d3526baf6892002c90410217f9472272d970',
    10,
    27567,
  ),
  ArtistBank(
    'Oliver Hartmann',
    '2023/12/OliverHartmannGM40.gm40memory',
    'c93fe0e12c86cd045f2c478fc3a4888864b3b80621cb36b35178132a19d19d32',
    4,
    27191,
  ),
  ArtistBank(
    'Steve Stine',
    '2023/12/SteveStineGM40.gm40memory',
    '3e3e153aaf739c533eba6b56c7885d508d908c5869cfc894fd5221f4f3db6605',
    10,
    27500,
  ),
  ArtistBank(
    'Timmy Rough',
    '2023/12/TimmyRoughGM40.gm40memory',
    'ca5df6046f6de2cdd1755da324cd6bf3bacf6c66e3a9220fb2e0809502594d46',
    10,
    27543,
  ),
  ArtistBank(
    'Uwe Sicks PFP',
    '2023/12/UweSicksPFPGM40.gm40memory',
    '82021ca4d6ce4586d6916d4ea4d57b7ba48f4c3ecb01cf61a21f563899f24a13',
    10,
    27602,
  ),
];
