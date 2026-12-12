import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';

void main() {
  final owner = AdminDraftOwner(
    accountId: '10000000-0000-4000-8000-000000000001',
  );
  final digest = 'a' * 40;
  test('image descriptor equality includes exact owner and digest', () {
    final first = AdminSubmissionStagedAsset(owner: owner, digest: digest);
    final same = AdminSubmissionStagedAsset(owner: owner, digest: digest);
    expect(first, same);
    expect(first.hashCode, same.hashCode);
    expect(
      first,
      isNot(
        AdminSubmissionStagedAsset(
          owner: AdminDraftOwner(accountId: owner.accountId),
          digest: digest,
        ),
      ),
    );
    expect(
      first,
      isNot(AdminSubmissionStagedAsset(owner: owner, digest: 'b' * 40)),
    );
    expect(
      () => AdminSubmissionStagedAsset(owner: owner, digest: 'A' * 40),
      throwsArgumentError,
    );
  });
}
