import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Encrypted, user-scoped backup and missing-only recovery for financial data.
/// No service-account or privileged backend access is used.
class FinanceBackupService {
  FinanceBackupService({
    FirebaseFirestore? firestore,
    FirebaseAuth? firebaseAuth,
    DateTime Function()? clock,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = firebaseAuth ?? FirebaseAuth.instance,
       _clock = clock ?? DateTime.now;

  static const formatName = 'financeai-encrypted-backup';
  static const formatVersion = 1;
  static const kdfIterations = 600000;
  static const maximumFileBytes = 50 * 1024 * 1024;
  static const maximumRecordsPerCollection = 20000;
  static const restoreTransactionSize = 100;
  static const _aad = 'financeai-encrypted-backup:v1';

  static const _transactionFields = {
    'amount',
    'description',
    'category',
    'date',
    'type',
    'source',
    'categorySource',
    'merchant',
    'rawText',
    'importFingerprint',
    'createdAt',
    'updatedAt',
  };
  static const _budgetFields = {
    'category',
    'limit',
    'month',
    'year',
    'createdAt',
    'updatedAt',
  };
  static const _goalFields = {
    'name',
    'category',
    'targetAmount',
    'initialSavedAmount',
    'targetDate',
    'createdAt',
    'updatedAt',
  };
  static const _contributionFields = {'amount', 'contributedAt', 'createdAt'};
  static const _profileFields = {
    'name',
    'email',
    'createdAt',
    'investmentRiskPreference',
  };
  static const _preferenceFields = {
    'expenseNotifications',
    'budgetNotifications',
    'goalReminders',
    'unusualSpendingAlerts',
  };
  static const _expenseCategories = {
    'Food',
    'Travel',
    'Shopping',
    'Bills',
    'Health',
    'Education',
    'Entertainment',
    'Transfer',
    'Other',
    'Uncategorized',
  };
  static const _incomeCategories = {
    'Salary',
    'Freelance',
    'Business',
    'Investment',
    'Bonus',
    'Other',
    'Gift',
    'Refund',
    'Uncategorized',
  };
  static const _budgetCategories = {
    'Food',
    'Travel',
    'Shopping',
    'Bills',
    'Health',
    'Entertainment',
    'Other',
    // These finite legacy values are still accepted by the Firestore rule
    // for safe restoration of historical budgets.
    'Education',
    'Transfer',
    'Uncategorized',
  };
  static const _goalCategories = {
    'Emergency Fund',
    'Education',
    'Travel',
    'Vehicle',
    'Home',
    'Technology',
    'Other',
  };

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final DateTime Function() _clock;

  String get _uid {
    final value = _auth.currentUser?.uid;
    if (value == null || value.isEmpty) {
      throw const FinanceBackupException('Sign in to back up or restore data.');
    }
    return value;
  }

  DocumentReference<Map<String, dynamic>> _userDocument(String uid) =>
      _firestore.collection('users').doc(uid);

  /// Returns an encrypted JSON envelope. Plain financial JSON is never saved.
  Future<Uint8List> createBackupFile(String password) async {
    _validatePassword(password);
    final uid = _uid;
    try {
      final userRef = _userDocument(uid);
      final profile = await userRef.get();
      if (!profile.exists) {
        throw const FinanceBackupException(
          'The signed-in account has no profile to back up.',
        );
      }

      final transactionsFuture = userRef.collection('transactions').get();
      final budgetsFuture = userRef.collection('budgets').get();
      final goalsFuture = userRef.collection('goals').get();
      final preferencesFuture = userRef
          .collection('notificationSettings')
          .doc('preferences')
          .get();
      final transactions = await transactionsFuture;
      final budgets = await budgetsFuture;
      final goals = await goalsFuture;
      final preferences = await preferencesFuture;
      _checkRecordCount(transactions.docs.length, 'transactions');
      _checkRecordCount(budgets.docs.length, 'budgets');
      _checkRecordCount(goals.docs.length, 'goals');

      final goalsWithContributions = await Future.wait(
        goals.docs.map((goal) async {
          final contributions = await goal.reference
              .collection('contributions')
              .get();
          _checkRecordCount(contributions.docs.length, 'contributions');
          return <String, dynamic>{
            'id': goal.id,
            'data': _encodeMap(goal.data()),
            'contributions': contributions.docs
                .map((doc) => _backupDocument(doc.id, doc.data()))
                .toList(growable: false),
          };
        }),
      );

      final payload = <String, dynamic>{
        'schemaVersion': formatVersion,
        'ownerUid': uid,
        'createdAt': _clock().toUtc().toIso8601String(),
        'profile': _encodeMap(profile.data() ?? const <String, dynamic>{}),
        'transactions': transactions.docs
            .map((doc) => _backupDocument(doc.id, doc.data()))
            .toList(growable: false),
        'budgets': budgets.docs
            .map((doc) => _backupDocument(doc.id, doc.data()))
            .toList(growable: false),
        'goals': goalsWithContributions,
        'notificationPreferences': preferences.exists
            ? _encodeMap(preferences.data() ?? const <String, dynamic>{})
            : null,
      };
      final plainBytes = utf8.encode(jsonEncode(payload));
      if (plainBytes.length > maximumFileBytes) {
        throw const FinanceBackupException(
          'This backup is too large to create as a single file.',
        );
      }
      return await _encrypt(plainBytes, password);
    } on FinanceBackupException {
      rethrow;
    } on FirebaseException catch (error) {
      throw FinanceBackupException(_firestoreMessage(error));
    } on Object {
      throw const FinanceBackupException(
        'Unable to create the backup. Check your connection and try again.',
      );
    }
  }

  /// Decrypts and validates the entire file before any Firestore write.
  Future<ValidatedFinanceBackup> validateBackupFile(
    Uint8List fileBytes,
    String password,
  ) async {
    _validatePassword(password);
    final uid = _uid;
    if (fileBytes.isEmpty || fileBytes.length > maximumFileBytes) {
      throw const FinanceBackupException(
        'The selected backup file is empty or too large.',
      );
    }
    try {
      final envelope = jsonDecode(utf8.decode(fileBytes));
      if (envelope is! Map<String, dynamic>) {
        throw const FinanceBackupException('This is not a FinanceAI backup.');
      }
      final plain = await _decrypt(envelope, password);
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! Map<String, dynamic>) {
        throw const FinanceBackupException('The backup contents are invalid.');
      }
      return _validatePayload(
        _decodeValue(decoded) as Map<String, dynamic>,
        uid,
      );
    } on FinanceBackupException {
      rethrow;
    } on FormatException {
      throw const FinanceBackupException(
        'The password is incorrect or the backup file is damaged.',
      );
    } on Object {
      throw const FinanceBackupException(
        'The password is incorrect or the backup file is damaged.',
      );
    }
  }

  /// Adds only absent documents. Each bounded Firestore transaction checks
  /// document existence and writes together, making retries idempotent.
  Future<BackupRestoreResult> restoreBackup(
    ValidatedFinanceBackup backup,
  ) async {
    if (_uid != backup.ownerUid) {
      throw const FinanceBackupException(
        'This backup belongs to a different FinanceAI account.',
      );
    }
    final counters = _RestoreCounters();
    final blockedIds = backup._blockedGoalIds;
    final userRef = _userDocument(backup.ownerUid);
    final stages = <List<_RestoreEntry>>[
      [
        _RestoreEntry(
          reference: userRef,
          data: _profileCreateData(backup._payload['profile'] as Map),
          canRestore: true,
        ),
      ],
      if (backup._payload['notificationPreferences'] != null)
        [
          _RestoreEntry(
            reference: userRef
                .collection('notificationSettings')
                .doc('preferences'),
            data: Map<String, dynamic>.from(
              backup._payload['notificationPreferences'] as Map,
            ),
            canRestore: true,
          ),
        ],
      _entriesForCollection(
        backup._payload['transactions'] as List,
        userRef.collection('transactions'),
        _transactionCreateData,
        _isTransactionRuleCompatible,
      ),
      _entriesForCollection(
        backup._payload['budgets'] as List,
        userRef.collection('budgets'),
        _budgetCreateData,
        (data) => _budgetCategories.contains(data['category']),
      ),
      _entriesForCollection(
        backup._payload['goals'] as List,
        userRef.collection('goals'),
        _goalCreateData,
        (data) =>
            data['category'] == null ||
            _goalCategories.contains(data['category']),
      ),
      _contributionEntries(backup, userRef, blockedIds),
    ];

    for (final stage in stages) {
      if (stage.isEmpty) continue;
      for (
        var offset = 0;
        offset < stage.length;
        offset += restoreTransactionSize
      ) {
        if (_auth.currentUser?.uid != backup.ownerUid) {
          counters.failed += stage.length - offset;
          counters.remaining += stages
              .skip(stages.indexOf(stage) + 1)
              .fold<int>(0, (total, values) => total + values.length);
          return counters.result;
        }
        final page = stage
            .skip(offset)
            .take(restoreTransactionSize)
            .toList(growable: false);
        try {
          await _firestore.runTransaction((transaction) async {
            final snapshots =
                <_RestoreEntry, DocumentSnapshot<Map<String, dynamic>>>{};
            final parents = <DocumentReference<Map<String, dynamic>>, bool>{};
            for (final entry in page) {
              snapshots[entry] = await transaction.get(entry.reference);
              final parent = entry.parentGoal;
              if (parent != null && !parents.containsKey(parent)) {
                parents[parent] = (await transaction.get(parent)).exists;
              }
            }
            for (final entry in page) {
              final snapshot = snapshots[entry]!;
              if (snapshot.exists) {
                entry.outcome = _EntryOutcome.skipped;
              } else if (!entry.canRestore) {
                entry.outcome = _EntryOutcome.blocked;
              } else if (entry.parentGoal != null &&
                  parents[entry.parentGoal] != true) {
                entry.outcome = _EntryOutcome.failed;
              } else {
                entry.outcome = _EntryOutcome.restored;
                transaction.set(entry.reference, entry.data);
              }
            }
          });
          for (final entry in page) {
            switch (entry.outcome) {
              case _EntryOutcome.restored:
                counters.restored++;
              case _EntryOutcome.skipped:
                counters.skipped++;
              case _EntryOutcome.failed:
                counters.failed++;
              case _EntryOutcome.blocked:
                counters.blocked++;
              case null:
                counters.failed++;
            }
          }
        } on FirebaseException {
          counters.failed += page.length;
          counters.remaining += stage.length - offset - page.length;
          counters.remaining += stages
              .skip(stages.indexOf(stage) + 1)
              .fold<int>(0, (total, values) => total + values.length);
          return counters.result;
        } on Object {
          counters.failed += page.length;
          counters.remaining += stage.length - offset - page.length;
          counters.remaining += stages
              .skip(stages.indexOf(stage) + 1)
              .fold<int>(0, (total, values) => total + values.length);
          return counters.result;
        }
      }
    }
    return counters.result;
  }

  Future<Uint8List> _encrypt(List<int> plainBytes, String password) async {
    final random = math.Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final kdf = Pbkdf2.hmacSha256(iterations: kdfIterations, bits: 256);
    final key = await kdf.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final secretBox = await AesGcm.with256bits().encrypt(
      plainBytes,
      secretKey: key,
      aad: utf8.encode(_aad),
    );
    final envelope = <String, dynamic>{
      'format': formatName,
      'version': formatVersion,
      'kdf': 'pbkdf2-hmac-sha256',
      'iterations': kdfIterations,
      'salt': base64Encode(salt),
      'cipher': 'aes-256-gcm',
      'nonce': base64Encode(secretBox.nonce),
      'mac': base64Encode(secretBox.mac.bytes),
      'ciphertext': base64Encode(secretBox.cipherText),
    };
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(envelope)));
    if (bytes.length > maximumFileBytes) {
      throw const FinanceBackupException(
        'This backup is too large to create as a single file.',
      );
    }
    return bytes;
  }

  Future<List<int>> _decrypt(
    Map<String, dynamic> envelope,
    String password,
  ) async {
    const keys = {
      'format',
      'version',
      'kdf',
      'iterations',
      'salt',
      'cipher',
      'nonce',
      'mac',
      'ciphertext',
    };
    if (envelope.keys.toSet().difference(keys).isNotEmpty ||
        !envelope.keys.toSet().containsAll(keys) ||
        envelope['format'] != formatName ||
        envelope['version'] != formatVersion ||
        envelope['kdf'] != 'pbkdf2-hmac-sha256' ||
        envelope['iterations'] != kdfIterations ||
        envelope['cipher'] != 'aes-256-gcm') {
      throw const FinanceBackupException(
        'This backup format or encryption settings are unsupported.',
      );
    }
    List<int> decode(String key, int expectedLength) {
      final value = envelope[key];
      if (value is! String) throw const FormatException();
      final bytes = base64Decode(value);
      if (expectedLength > 0 && bytes.length != expectedLength) {
        throw const FormatException();
      }
      return bytes;
    }

    final salt = decode('salt', 16);
    final nonce = decode('nonce', 12);
    final mac = Mac(decode('mac', 16));
    final ciphertext = decode('ciphertext', 0);
    if (ciphertext.isEmpty || ciphertext.length > maximumFileBytes) {
      throw const FormatException();
    }
    final key = await Pbkdf2.hmacSha256(
      iterations: kdfIterations,
      bits: 256,
    ).deriveKeyFromPassword(password: password, nonce: salt);
    return AesGcm.with256bits().decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: mac),
      secretKey: key,
      aad: utf8.encode(_aad),
    );
  }

  ValidatedFinanceBackup _validatePayload(
    Map<String, dynamic> data,
    String uid,
  ) {
    const keys = {
      'schemaVersion',
      'ownerUid',
      'createdAt',
      'profile',
      'transactions',
      'budgets',
      'goals',
      'notificationPreferences',
    };
    if (data.keys.toSet().difference(keys).isNotEmpty ||
        !data.keys.toSet().containsAll(keys) ||
        data['schemaVersion'] != formatVersion ||
        data['ownerUid'] != uid ||
        DateTime.tryParse(data['createdAt'] as String? ?? '') == null) {
      if (data['ownerUid'] is String && data['ownerUid'] != uid) {
        throw const FinanceBackupException(
          'This backup belongs to a different FinanceAI account.',
        );
      }
      throw const FinanceBackupException(
        'The backup is incomplete or uses an unsupported version.',
      );
    }
    final profile = data['profile'];
    if (profile is! Map<String, dynamic>) {
      throw const FinanceBackupException('The profile data is invalid.');
    }
    _validateProfile(profile);
    final transactions = _requireList(data, 'transactions');
    final budgets = _requireList(data, 'budgets');
    final goals = _requireList(data, 'goals');
    _checkRecordCount(transactions.length, 'transactions');
    _checkRecordCount(budgets.length, 'budgets');
    _checkRecordCount(goals.length, 'goals');
    _validateUniqueIds(transactions, 'transactions');
    _validateUniqueIds(budgets, 'budgets');
    var contributionCount = 0;
    final blockedGoals = <String>{};
    final seenGoalIds = <String>{};
    for (final item in transactions) {
      final record = _requireRecord(item, _transactionFields, 'transaction');
      _validateTransaction(record);
    }
    for (final item in budgets) {
      final record = _requireRecord(item, _budgetFields, 'budget');
      _validateBudget(record);
    }
    for (final item in goals) {
      if (item.keys.toSet().difference({
            'id',
            'data',
            'contributions',
          }).isNotEmpty ||
          !item.keys.toSet().containsAll({'id', 'data', 'contributions'})) {
        throw const FinanceBackupException('A savings goal record is invalid.');
      }
      final id = _validateDocumentId(item['id']);
      if (!seenGoalIds.add(id)) {
        throw const FinanceBackupException(
          'The backup contains duplicate goal IDs.',
        );
      }
      final record = _requireData(item['data'], _goalFields, 'goal');
      _validateGoal(record);
      if (!_isGoalRuleCompatible(record)) blockedGoals.add(id);
      final contributions = item['contributions'];
      if (contributions is! List) {
        throw const FinanceBackupException('Goal contributions are invalid.');
      }
      _checkRecordCount(contributions.length, 'contributions');
      _validateUniqueIds(contributions, 'goal contributions');
      contributionCount += contributions.length;
      for (final contribution in contributions) {
        final contributionRecord = _requireRecord(
          contribution,
          _contributionFields,
          'contribution',
        );
        _validateContribution(contributionRecord);
      }
    }
    if (contributionCount > maximumRecordsPerCollection) {
      throw const FinanceBackupException(
        'This backup contains too many goal contributions.',
      );
    }
    for (final item in goals) {
      final goalId = item['id'] as String;
      if (blockedGoals.contains(goalId)) {
        final contributions = item['contributions'] as List;
        for (final contribution in contributions) {
          blockedGoals.add('$goalId/${contribution['id']}');
        }
      }
    }
    final preferences = data['notificationPreferences'];
    if (preferences != null) {
      if (preferences is! Map<String, dynamic> ||
          preferences.keys.toSet().difference(_preferenceFields).isNotEmpty ||
          !_preferenceFields.every((key) => preferences[key] is bool)) {
        throw const FinanceBackupException(
          'Notification preference data is invalid.',
        );
      }
    }

    final blockedTransactionCount = transactions.where((item) {
      return !_isTransactionRuleCompatible(
        item['data'] as Map<String, dynamic>,
      );
    }).length;
    final blockedBudgetCount = budgets.where((item) {
      return !_budgetCategories.contains(
        (item['data'] as Map<String, dynamic>)['category'],
      );
    }).length;
    final blockedGoalCount = goals
        .where((item) => blockedGoals.contains(item['id'] as String))
        .length;
    final blockedContributionCount = blockedGoals.length - blockedGoalCount;
    return ValidatedFinanceBackup._(
      ownerUid: uid,
      payload: data,
      blockedGoalIds: blockedGoals,
      counts: BackupRecordCounts(
        profiles: 1,
        transactions: transactions.length,
        budgets: budgets.length,
        goals: goals.length,
        contributions: contributionCount,
        notificationPreferences: preferences == null ? 0 : 1,
        ruleBlocked:
            blockedTransactionCount +
            blockedBudgetCount +
            blockedGoalCount +
            blockedContributionCount,
      ),
    );
  }

  void _validateProfile(Map<String, dynamic> data) {
    if (data.keys.toSet().difference(_profileFields).isNotEmpty ||
        data['name'] is! String ||
        (data['name'] as String).trim().isEmpty ||
        (data['name'] as String).length > 100 ||
        data['email'] is! String ||
        (data['email'] as String).trim().isEmpty ||
        (data['email'] as String).length > 254 ||
        (data.containsKey('investmentRiskPreference') &&
            data['investmentRiskPreference'] != null &&
            !const {
              'low',
              'medium',
              'high',
            }.contains(data['investmentRiskPreference']))) {
      throw const FinanceBackupException('The profile fields are invalid.');
    }
    _validateOptionalTimestamp(data, 'createdAt');
  }

  void _validateTransaction(Map<String, dynamic> data) {
    _requireFields(data, {
      'amount',
      'description',
      'category',
      'date',
      'type',
    }, 'transaction');
    _validatePositiveAmount(data['amount'], 'transaction');
    if (data['description'] is! String ||
        (data['description'] as String).trim().isEmpty ||
        data['category'] is! String ||
        (data['category'] as String).trim().isEmpty ||
        !_isDate(data['date']) ||
        !const {'expense', 'income'}.contains(data['type']) ||
        (data.containsKey('source') &&
            data['source'] != null &&
            !const {'manual', 'csv', 'sms'}.contains(data['source'])) ||
        (data.containsKey('categorySource') &&
            data['categorySource'] != null &&
            !const {
              'user',
              'pending',
              'ai',
              'user_corrected',
            }.contains(data['categorySource']))) {
      throw const FinanceBackupException('A transaction has invalid fields.');
    }
    for (final key in ['merchant', 'rawText', 'importFingerprint']) {
      if (data.containsKey(key) && data[key] != null && data[key] is! String) {
        throw const FinanceBackupException('A transaction has invalid fields.');
      }
    }
    _validateOptionalTimestamp(data, 'createdAt');
    _validateOptionalTimestamp(data, 'updatedAt');
  }

  void _validateBudget(Map<String, dynamic> data) {
    _requireFields(data, {'category', 'limit', 'month', 'year'}, 'budget');
    _validatePositiveAmount(data['limit'], 'budget');
    if (data['category'] is! String ||
        (data['category'] as String).trim().isEmpty ||
        data['month'] is! int ||
        (data['month'] as int) < 1 ||
        (data['month'] as int) > 12 ||
        data['year'] is! int ||
        (data['year'] as int) < 2000 ||
        (data['year'] as int) > 2100) {
      throw const FinanceBackupException('A budget has invalid fields.');
    }
    _validateOptionalTimestamp(data, 'createdAt');
    _validateOptionalTimestamp(data, 'updatedAt');
  }

  void _validateGoal(Map<String, dynamic> data) {
    _requireFields(data, {
      'name',
      'targetAmount',
      'initialSavedAmount',
      'targetDate',
    }, 'goal');
    _validatePositiveAmount(data['targetAmount'], 'goal');
    if (data['name'] is! String ||
        (data['name'] as String).trim().isEmpty ||
        (data['name'] as String).length > 100 ||
        !_isAmount(data['initialSavedAmount']) ||
        (data['initialSavedAmount'] as num) < 0 ||
        !_isDate(data['targetDate']) ||
        (data.containsKey('category') &&
            data['category'] != null &&
            data['category'] is! String)) {
      throw const FinanceBackupException('A savings goal has invalid fields.');
    }
    _validateOptionalTimestamp(data, 'createdAt');
    _validateOptionalTimestamp(data, 'updatedAt');
  }

  void _validateContribution(Map<String, dynamic> data) {
    _requireFields(data, {'amount', 'contributedAt'}, 'contribution');
    _validatePositiveAmount(data['amount'], 'contribution');
    if (!_isDate(data['contributedAt'])) {
      throw const FinanceBackupException(
        'A goal contribution has an invalid date.',
      );
    }
    _validateOptionalTimestamp(data, 'createdAt');
  }

  bool _isTransactionRuleCompatible(Map<String, dynamic> data) {
    final categoryAllowed = data['type'] == 'expense'
        ? _expenseCategories.contains(data['category'])
        : _incomeCategories.contains(data['category']);
    final source = data['source'] ?? 'manual';
    final categorySource = data['categorySource'] ?? 'user';
    return categoryAllowed &&
        const {'manual', 'csv', 'sms'}.contains(source) &&
        const {
          'user',
          'pending',
          'ai',
          'user_corrected',
        }.contains(categorySource);
  }

  bool _isGoalRuleCompatible(Map<String, dynamic> data) =>
      data['category'] == null || _goalCategories.contains(data['category']);

  void _validateOptionalTimestamp(Map<String, dynamic> data, String key) {
    if (data.containsKey(key) && data[key] != null && !_isDate(data[key])) {
      throw FinanceBackupException('A record has an invalid $key timestamp.');
    }
  }

  void _requireFields(
    Map<String, dynamic> data,
    Set<String> required,
    String label,
  ) {
    if (data.keys.toSet().difference(switch (label) {
          'transaction' => _transactionFields,
          'budget' => _budgetFields,
          'goal' => _goalFields,
          _ => _contributionFields,
        }).isNotEmpty ||
        !data.keys.toSet().containsAll(required)) {
      throw FinanceBackupException(
        'A $label record has missing or unexpected fields.',
      );
    }
  }

  List<Map<String, dynamic>> _requireList(
    Map<String, dynamic> data,
    String key,
  ) {
    final value = data[key];
    if (value is! List) {
      throw FinanceBackupException('The $key collection is invalid.');
    }
    if (value.any((item) => item is! Map<String, dynamic>)) {
      throw FinanceBackupException('The $key collection is invalid.');
    }
    return value.cast<Map<String, dynamic>>();
  }

  void _validateUniqueIds(List<dynamic> records, String label) {
    final ids = <String>{};
    for (final record in records) {
      if (record is! Map<String, dynamic>) {
        throw FinanceBackupException('A $label backup entry is invalid.');
      }
      final id = record['id'];
      _validateDocumentId(id);
      if (!ids.add(id as String)) {
        throw FinanceBackupException(
          'The backup contains duplicate $label IDs.',
        );
      }
    }
  }

  Map<String, dynamic> _requireRecord(
    Object? value,
    Set<String> allowed,
    String label,
  ) {
    if (value is! Map<String, dynamic> ||
        value.keys.toSet().difference({'id', 'data'}).isNotEmpty ||
        !value.keys.toSet().containsAll({'id', 'data'})) {
      throw FinanceBackupException('A $label backup entry is invalid.');
    }
    _validateDocumentId(value['id']);
    return _requireData(value['data'], allowed, label);
  }

  Map<String, dynamic> _requireData(
    Object? value,
    Set<String> allowed,
    String label,
  ) {
    if (value is! Map<String, dynamic> ||
        value.keys.toSet().difference(allowed).isNotEmpty) {
      throw FinanceBackupException('A $label record has unexpected fields.');
    }
    return value;
  }

  List<_RestoreEntry> _entriesForCollection(
    List items,
    CollectionReference<Map<String, dynamic>> collection,
    Map<String, dynamic> Function(Map<String, dynamic>) createData,
    bool Function(Map<String, dynamic>) isRuleCompatible,
  ) => items
      .map((item) {
        final map = item as Map<String, dynamic>;
        final data = Map<String, dynamic>.from(map['data'] as Map);
        return _RestoreEntry(
          reference: collection.doc(map['id'] as String),
          data: createData(data),
          canRestore: isRuleCompatible(data),
        );
      })
      .toList(growable: false);

  List<_RestoreEntry> _contributionEntries(
    ValidatedFinanceBackup backup,
    DocumentReference<Map<String, dynamic>> userRef,
    Set<String> blockedGoalIds,
  ) {
    final entries = <_RestoreEntry>[];
    for (final goalValue in backup._payload['goals'] as List) {
      final goal = goalValue as Map<String, dynamic>;
      final goalId = goal['id'] as String;
      final goalRef = userRef.collection('goals').doc(goalId);
      for (final contributionValue in goal['contributions'] as List) {
        final contribution = contributionValue as Map<String, dynamic>;
        final contributionData = Map<String, dynamic>.from(
          contribution['data'] as Map,
        );
        entries.add(
          _RestoreEntry(
            reference: goalRef
                .collection('contributions')
                .doc(contribution['id'] as String),
            data: _contributionCreateData(contributionData),
            canRestore:
                !blockedGoalIds.contains(goalId) &&
                _isGoalRuleCompatible(
                  (goal['data'] as Map).cast<String, dynamic>(),
                ),
            parentGoal: goalRef,
          ),
        );
      }
    }
    return entries;
  }

  Map<String, dynamic> _profileCreateData(Map<dynamic, dynamic> source) => {
    'name': source['name'],
    'email': source['email'],
    'createdAt': FieldValue.serverTimestamp(),
    if (source['investmentRiskPreference'] is String)
      'investmentRiskPreference': source['investmentRiskPreference'],
  };

  Map<String, dynamic> _transactionCreateData(Map<String, dynamic> source) => {
    for (final entry in source.entries)
      if (entry.key != 'createdAt' &&
          entry.key != 'updatedAt' &&
          entry.key != 'source' &&
          entry.key != 'categorySource' &&
          entry.key != 'date')
        entry.key: _firestoreValue(entry.value),
    'date': Timestamp.fromDate(_parseBackupDate(source['date'])!),
    'source': source['source'] ?? 'manual',
    'categorySource': source['categorySource'] ?? 'user',
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  Map<String, dynamic> _budgetCreateData(Map<String, dynamic> source) => {
    'category': source['category'],
    'limit': source['limit'],
    'month': source['month'],
    'year': source['year'],
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  Map<String, dynamic> _goalCreateData(Map<String, dynamic> source) => {
    'name': source['name'],
    if (source['category'] != null) 'category': source['category'],
    'targetAmount': source['targetAmount'],
    'initialSavedAmount': source['initialSavedAmount'],
    'targetDate': Timestamp.fromDate(_parseBackupDate(source['targetDate'])!),
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  Map<String, dynamic> _contributionCreateData(Map<String, dynamic> source) => {
    'amount': source['amount'],
    'contributedAt': Timestamp.fromDate(
      _parseBackupDate(source['contributedAt'])!,
    ),
    'createdAt': FieldValue.serverTimestamp(),
  };

  Map<String, dynamic> _encodeMap(Map<String, dynamic> source) => {
    for (final entry in source.entries) entry.key: _encodeValue(entry.value),
  };

  Object? _encodeValue(Object? value) {
    if (value is Timestamp) {
      return {
        '\$type': 'timestamp',
        'value': value.toDate().toUtc().toIso8601String(),
      };
    }
    if (value is DateTime) {
      return {'\$type': 'timestamp', 'value': value.toUtc().toIso8601String()};
    }
    if (value is Map<String, dynamic>) return _encodeMap(value);
    if (value is List) return value.map(_encodeValue).toList(growable: false);
    if (value == null || value is String || value is bool || value is num) {
      return value;
    }
    throw const FinanceBackupException(
      'A record contains a value that this backup version cannot preserve.',
    );
  }

  Object? _firestoreValue(Object? value) {
    if (value is DateTime) return Timestamp.fromDate(value);
    if (value is Map<String, dynamic>) {
      return value.map((key, item) => MapEntry(key, _firestoreValue(item)));
    }
    if (value is List) {
      return value.map(_firestoreValue).toList(growable: false);
    }
    return value;
  }

  static Object? _decodeValue(Object? value) {
    if (value is Map<String, dynamic> &&
        value.keys.toSet().containsAll({'\$type', 'value'}) &&
        value['\$type'] == 'timestamp' &&
        value['value'] is String) {
      final parsed = DateTime.tryParse(value['value'] as String);
      if (parsed == null) throw const FormatException();
      return parsed;
    }
    if (value is Map<String, dynamic>) {
      return value.map((key, item) => MapEntry(key, _decodeValue(item)));
    }
    if (value is List) return value.map(_decodeValue).toList(growable: false);
    return value;
  }

  Map<String, dynamic> _backupDocument(String id, Map<String, dynamic> data) =>
      {'id': id, 'data': _encodeMap(data)};

  String _validateDocumentId(Object? id) {
    if (id is! String || id.isEmpty || id.contains('/') || id.length > 1500) {
      throw const FinanceBackupException('A backup record ID is invalid.');
    }
    return id;
  }

  bool _isDate(Object? value) => _parseBackupDate(value) != null;

  DateTime? _parseBackupDate(Object? value) {
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  bool _isAmount(Object? value) =>
      value is num && value is! bool && value.toDouble().isFinite;

  void _validatePositiveAmount(Object? value, String label) {
    if (!_isAmount(value) || (value as num) <= 0) {
      throw FinanceBackupException(
        'A $label amount must be finite and positive.',
      );
    }
  }

  void _checkRecordCount(int count, String label) {
    if (count > maximumRecordsPerCollection) {
      throw FinanceBackupException(
        'The $label collection is too large to back up.',
      );
    }
  }

  void _validatePassword(String password) {
    if (password.length < 12 || password.length > 256) {
      throw const FinanceBackupException(
        'Use a backup password between 12 and 256 characters.',
      );
    }
  }

  String _firestoreMessage(FirebaseException error) => switch (error.code) {
    'permission-denied' =>
      'You do not have permission to back up or restore these records.',
    'unavailable' || 'deadline-exceeded' =>
      'Connection interrupted. Retry the backup or restore safely.',
    _ => 'Firestore could not complete the backup operation.',
  };

  static List<Map<String, dynamic>> _decodeRecords(List<dynamic> records) =>
      records
          .cast<Map<String, dynamic>>()
          .map(
            (record) => {
              'id': record['id'],
              'data': _decodeValue(record['data']) as Map<String, dynamic>,
            },
          )
          .toList(growable: false);

  static Map<String, dynamic> decodeMap(Map<String, dynamic> value) =>
      _decodeValue(value) as Map<String, dynamic>;

  static List<Map<String, dynamic>> requireRecords(
    Map<String, dynamic> payload,
    String key,
  ) {
    final value = payload[key];
    if (value is! List || value.any((item) => item is! Map<String, dynamic>)) {
      throw FinanceBackupException('The $key collection is invalid.');
    }
    return _decodeRecords(value);
  }
}

class ValidatedFinanceBackup {
  ValidatedFinanceBackup._({
    required this.ownerUid,
    required Map<String, dynamic> payload,
    required Set<String> blockedGoalIds,
    required this.counts,
  }) : _payload = _decodePayload(payload),
       _blockedGoalIds = blockedGoalIds;

  final String ownerUid;
  final BackupRecordCounts counts;
  final Map<String, dynamic> _payload;
  final Set<String> _blockedGoalIds;

  static Map<String, dynamic> _decodePayload(Map<String, dynamic> value) {
    final payload = Map<String, dynamic>.from(value);
    payload['profile'] = FinanceBackupService.decodeMap(
      value['profile'] as Map<String, dynamic>,
    );
    payload['transactions'] = FinanceBackupService.requireRecords(
      value,
      'transactions',
    );
    payload['budgets'] = FinanceBackupService.requireRecords(value, 'budgets');
    final goals = value['goals'] as List;
    payload['goals'] = goals
        .map((value) {
          final goal = Map<String, dynamic>.from(value as Map);
          goal['data'] = FinanceBackupService.decodeMap(
            goal['data'] as Map<String, dynamic>,
          );
          goal['contributions'] = FinanceBackupService.requireRecords({
            'contributions': goal['contributions'],
          }, 'contributions');
          return goal;
        })
        .toList(growable: false);
    final preferences = value['notificationPreferences'];
    payload['notificationPreferences'] = preferences == null
        ? null
        : FinanceBackupService.decodeMap(preferences as Map<String, dynamic>);
    return payload;
  }
}

class BackupRecordCounts {
  const BackupRecordCounts({
    required this.profiles,
    required this.transactions,
    required this.budgets,
    required this.goals,
    required this.contributions,
    required this.notificationPreferences,
    required this.ruleBlocked,
  });

  final int profiles;
  final int transactions;
  final int budgets;
  final int goals;
  final int contributions;
  final int notificationPreferences;
  final int ruleBlocked;
  int get total =>
      profiles +
      transactions +
      budgets +
      goals +
      contributions +
      notificationPreferences;
  int get potentiallyRestorable => total - ruleBlocked;
}

class BackupRestoreResult {
  const BackupRestoreResult({
    required this.restored,
    required this.skipped,
    required this.ruleBlocked,
    required this.failed,
    required this.remaining,
  });
  final int restored;
  final int skipped;
  final int ruleBlocked;
  final int failed;
  final int remaining;
}

class FinanceBackupException implements Exception {
  const FinanceBackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _RestoreEntry {
  _RestoreEntry({
    required this.reference,
    required this.data,
    required this.canRestore,
    this.parentGoal,
  });
  final DocumentReference<Map<String, dynamic>> reference;
  final Map<String, dynamic> data;
  final bool canRestore;
  final DocumentReference<Map<String, dynamic>>? parentGoal;
  _EntryOutcome? outcome;
}

enum _EntryOutcome { restored, skipped, blocked, failed }

class _RestoreCounters {
  int restored = 0;
  int skipped = 0;
  int blocked = 0;
  int failed = 0;
  int remaining = 0;
  BackupRestoreResult get result => BackupRestoreResult(
    restored: restored,
    skipped: skipped,
    ruleBlocked: blocked,
    failed: failed,
    remaining: remaining,
  );
}
