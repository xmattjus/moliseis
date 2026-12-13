import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';

void main() {
  final owner = AdminEditorOwner(
    accountId: '10000000-0000-4000-8000-000000000001',
  );
  final digest = 'a' * 40;
  test('image descriptor equality includes exact owner and digest', () {
    final first = AdminSelectedAsset(owner: owner, digest: digest);
    final same = AdminSelectedAsset(owner: owner, digest: digest);
    expect(first, same);
    expect(first.hashCode, same.hashCode);
    expect(
      first,
      isNot(
        AdminSelectedAsset(
          owner: AdminEditorOwner(accountId: owner.accountId),
          digest: digest,
        ),
      ),
    );
    expect(first, isNot(AdminSelectedAsset(owner: owner, digest: 'b' * 40)));
    expect(
      () => AdminSelectedAsset(owner: owner, digest: 'A' * 40),
      throwsArgumentError,
    );
  });
}
