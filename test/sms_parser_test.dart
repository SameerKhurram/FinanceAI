import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/services/sms/generic_financial_sms_parser.dart';
import 'package:ai_finance_app/services/sms/sms_transaction_parser.dart';

void main() {
  final parser = GenericFinancialSmsParser();

  ParsedSmsTransaction parseBody(String body) {
    return parser.parse(DeviceSmsMessage(body: body));
  }

  group('CASE A — merchant debit', () {
    test('extracts amount, expense type, date, and merchant', () {
      final result = parseBody(
        'PKR 2,500 has been debited from your account for purchase at ABC Store on 23-Oct-2026.',
      );

      expect(result.isFinancial, isTrue);
      expect(result.isValid, isTrue);
      expect(result.amount, 2500);
      expect(result.type, TransactionType.expense);
      expect(result.date, DateTime(2026, 10, 23));
      expect(result.description, 'ABC Store');
    });
  });

  group('debited for purpose extraction', () {
    final receivedAt = DateTime(2026, 11, 15, 12);

    test(
      'parses the exact Uber purpose without changing direction or amount',
      () {
        const body = 'PKR 2500 debited for Uber ride to office';
        final result = parser.parse(
          DeviceSmsMessage(body: body, receivedAt: receivedAt),
        );

        expect(result.isValid, isTrue);
        expect(result.type, TransactionType.expense);
        expect(result.amount, 2500);
        expect(result.date, receivedAt);
        expect(result.description, 'Uber ride to office');
        expect(result.toTransaction().rawText, body);
      },
    );

    test('matches case-insensitive phrase and flexible whitespace', () {
      final result = parser.parse(
        DeviceSmsMessage(
          body: 'PKR 2500   DEBITED   FOR\tUber   ride to office',
          receivedAt: receivedAt,
        ),
      );
      expect(result.description, 'Uber ride to office');
    });

    test('removes trailing reference, balance, timestamp, and boilerplate', () {
      final cases = <String, String>{
        'PKR 2500 debited for Uber ride to office Ref: 839201':
            'Uber ride to office',
        'PKR 2500 debited for Uber ride to office Available balance PKR 9000':
            'Uber ride to office',
        'PKR 2500 debited for Uber ride to office at 13:09 on 15-Nov-2026':
            'Uber ride to office',
        'PKR 2500 debited for Uber ride to office. If you have not done this transaction, please call support':
            'Uber ride to office',
      };
      for (final entry in cases.entries) {
        final parsed = parser.parse(
          DeviceSmsMessage(body: entry.key, receivedAt: receivedAt),
        );
        expect(parsed.description, entry.value, reason: entry.key);
      }
    });

    test(
      'empty and generic purposes keep the existing generic description',
      () {
        for (final body in [
          'PKR 2500 debited for ',
          'PKR 2500 debited for account',
          'PKR 2500 debited for transaction',
          'PKR 2500 debited from account',
        ]) {
          expect(
            parser
                .parse(DeviceSmsMessage(body: body, receivedAt: receivedAt))
                .description,
            'Debit transaction',
            reason: body,
          );
        }
      },
    );

    test('existing specific merchant extraction still takes precedence', () {
      const body = 'PKR 2500 debited for purchase at KFC on 15-Nov-2026';
      final parsed = parser.parse(
        DeviceSmsMessage(body: body, receivedAt: receivedAt),
      );
      expect(parsed.description, 'KFC');
    });

    test('existing Income extraction and categorization remain unchanged', () {
      const body = 'PKR 50000 credited to your account as salary';
      final parsed = parser.parse(
        DeviceSmsMessage(body: body, receivedAt: receivedAt),
      );
      expect(parsed.type, TransactionType.income);
      expect(parsed.description?.toLowerCase(), contains('salary'));
      expect(parsed.toTransaction().category, 'Salary');
      expect(parsed.toTransaction().categorySource, CategorySource.pending);
    });
  });

  group('amount formats', () {
    test('CASE B — PKR 3000 without comma is 3000, not 300', () {
      final result = parseBody(
        'PKR 3000 has been debited from your account for purchase at ABC Store on 25-Oct-2026.',
      );

      expect(result.amount, 3000);
      expect(result.type, TransactionType.expense);
      expect(result.description, 'ABC Store');
    });

    test('CASE C — PKR 3000.00', () {
      final result = parseBody(
        'PKR 3000.00 has been debited from your account for purchase at XYZ Store on 25-Oct-2026.',
      );

      expect(result.amount, 3000);
      expect(result.description, 'XYZ Store');
    });

    test('CASE D — PKR 3,000.00', () {
      final result = parseBody(
        'PKR 3,000.00 has been debited from your account for purchase at XYZ Store on 25-Oct-2026.',
      );

      expect(result.amount, 3000);
    });

    test('supports compact and grouped PKR amounts', () {
      expect(
        parseBody('PKR 300 has been debited from your account.').amount,
        300,
      );
      expect(
        parseBody('PKR 50,000 has been debited from your account.').amount,
        50000,
      );
      expect(
        parseBody('PKR 50000 has been debited from your account.').amount,
        50000,
      );
      expect(
        parseBody('PKR 50000.00 has been debited from your account.').amount,
        50000,
      );
    });
  });

  group('CASE E — credit/income', () {
    test('credited salary stays income and parses amount and date', () {
      final result = parseBody(
        'PKR 50000 has been credited to your account as salary on 25-Oct-2026.',
      );

      expect(result.isFinancial, isTrue);
      expect(result.amount, 50000);
      expect(result.type, TransactionType.income);
      expect(result.date, DateTime(2026, 10, 25));
      expect(result.description?.toLowerCase(), contains('salary'));
    });
  });

  group('directional classification', () {
    for (final body in [
      'PKR 20,000 credited to your account',
      'PKR 20,000 received from Ali',
      'PKR 20,000 payment received from Ali',
      'PKR 20,000 salary credited',
      'PKR 20,000 transfer received from Ali',
      'PKR 20,000 refund received',
      'PKR 20,000 refunded to your account',
    ]) {
      test(
        'income: $body',
        () => expect(parseBody(body).type, TransactionType.income),
      );
    }
    for (final body in [
      'PKR 5,000 debited from your account',
      'PKR 5,000 payment made to ABC Store',
      'PKR 5,000 sent to Ali',
      'PKR 5,000 transfer sent to Ali',
      'PKR 5,000 withdrawn from ATM',
      'PKR 5,000 card purchase at ABC Store',
    ]) {
      test(
        'expense: $body',
        () => expect(parseBody(body).type, TransactionType.expense),
      );
    }
    for (final body in [
      'PKR 5,000 credited to account after payment sent to Ali',
      'PKR 5,000 debit reversed; amount credited, then debited again',
      'PKR 5,000 received from Ali and transferred to Sara',
      'PKR 5,000 account balance notification',
    ]) {
      test('unresolved: $body', () {
        final parsed = parseBody(body);
        expect(parsed.isFinancial, isTrue);
        expect(parsed.isValid, isFalse);
        expect(parsed.validationError, contains('income or expense'));
        expect(() => parsed.toTransaction(), throwsStateError);
      });
    }
    test('income conversion retains SMS metadata', () {
      final parsed = parser.parse(
        const DeviceSmsMessage(
          body: 'PKR 20,000 received from Ali',
          address: 'BANK',
          receivedAt: null,
        ),
      );
      // Without a message date the parser cannot import; supply one for conversion.
      final dated = parser.parse(
        DeviceSmsMessage(
          body: 'PKR 20,000 received from Ali',
          address: 'BANK',
          receivedAt: DateTime(2026, 10, 25),
        ),
      );
      expect(parsed.isValid, isFalse);
      final tx = dated.toTransaction();
      expect(tx.type, TransactionType.income);
      expect(tx.category, 'Other');
      expect(tx.categorySource, CategorySource.pending);
      expect(tx.source, TransactionSource.sms);
      expect(tx.merchant, 'BANK');
      expect(tx.rawText, contains('received from Ali'));
    });
    test(
      'outgoing expense conversion uses pending Other and keeps its fingerprint',
      () {
        final dated = parser.parse(
          DeviceSmsMessage(
            body: 'PKR 5,000 paid to ABC Store',
            receivedAt: DateTime(2026, 10, 25),
          ),
        );
        expect(dated.isValid, isTrue);
        final first = dated.toTransaction();
        final second = dated.toTransaction();
        expect(first.type, TransactionType.expense);
        expect(first.category, 'Other');
        expect(first.categorySource, CategorySource.pending);
        expect(first.importFingerprint, second.importFingerprint);
      },
    );
    test(
      'incoming descriptions categorize only confirmed Income and stay pending',
      () {
        final cases = <String, String>{
          'Salary credited': 'Salary',
          'Freelance client payment': 'Freelance',
          'Business sales received': 'Business',
          'Dividend received': 'Investment',
          'Performance bonus received': 'Bonus',
          'Payment received': 'Other',
          'Birthday gift received': 'Other',
          'Refund received from store': 'Other',
        };
        for (final entry in cases.entries) {
          final parsed = ParsedSmsTransaction(
            rawMessage: DeviceSmsMessage(
              body: entry.key,
              receivedAt: DateTime(2026, 10, 25),
            ),
            isFinancial: true,
            amount: 2000,
            date: DateTime(2026, 10, 25),
            description: entry.key,
            type: TransactionType.income,
          );
          final transaction = parsed.toTransaction();
          expect(transaction.category, entry.value, reason: entry.key);
          expect(transaction.categorySource, CategorySource.pending);
          expect(transaction.type, TransactionType.income);
        }
      },
    );

    test(
      'generic parsed description may use matching raw context without mixing unrelated cues',
      () {
        ParsedSmsTransaction parsed(String description, String raw) =>
            ParsedSmsTransaction(
              rawMessage: DeviceSmsMessage(
                body: raw,
                receivedAt: DateTime(2026, 10, 25),
              ),
              isFinancial: true,
              amount: 1000,
              date: DateTime(2026, 10, 25),
              description: description,
              type: TransactionType.income,
            );
        expect(
          parsed(
            'Received from Ali',
            'Salary credited; received from Ali',
          ).toTransaction().category,
          'Salary',
        );
        expect(
          parsed(
            'Refund received',
            'Salary credited after refund',
          ).toTransaction().category,
          'Other',
        );
        expect(
          parsed(
            'Bank transaction',
            'Salary credited; gift to another account',
          ).toTransaction().category,
          'Other',
        );
      },
    );
  });

  group('CASE F — real bank format', () {
    test('extracts amount, expense, date, and not the helpline number', () {
      final result = parseBody(
        'PKR 2,035.00 has been debited at 13:09 on 24-Oct-2026 TID:942914, If you have not done this transaction, please inform us at 021111331331',
      );

      expect(result.isFinancial, isTrue);
      expect(result.isValid, isTrue);
      expect(result.amount, 2035);
      expect(result.type, TransactionType.expense);
      expect(result.date?.year, 2026);
      expect(result.date?.month, 10);
      expect(result.date?.day, 24);
      expect(result.description, isNot('021111331331'));
      expect(result.description, isNot(contains('021111331331')));
      expect(
        result.description,
        anyOf('Debit transaction', 'Bank transaction'),
      );
    });
  });

  group('transaction-focused descriptions', () {
    final cases = <String, String>{
      'PKR 20,000 payment received from Ali': 'Payment received from Ali',
      'PKR 20,000 received from Ali': 'Received from Ali',
      'PKR 5,000 sent to Ahmed': 'Sent to Ahmed',
      'PKR 5,000 paid to ABC Store': 'Paid to ABC Store',
      'PKR 5,000 card purchase at KFC': 'Purchase at KFC',
      "PKR 3,000 spent at McDonald's": "Spent at McDonald's",
      'PKR 10,000 withdrawn from ATM': 'Withdrawn from ATM',
      'PKR 10,000 refund received': 'Refund received',
      'Refund of PKR 3,000 received in your account': 'Refund received',
      'Refund of PKR 3,000 received from ABC Store':
          'Refund received from ABC Store',
    };
    for (final entry in cases.entries) {
      test(entry.key, () {
        expect(parseBody(entry.key).description, entry.value);
      });
    }

    test('refund description remains concise and rawText remains unchanged', () {
      const body =
          'Refund of PKR 3,000 received in your account. Ref: 942914, balance PKR 20,000';
      final result = parser.parse(
        DeviceSmsMessage(body: body, receivedAt: DateTime(2026, 11, 7)),
      );
      expect(result.type, TransactionType.income);
      expect(result.description, 'Refund received');
      expect(result.description, isNot(contains('942914')));
      expect(result.description, isNot(contains('20,000')));
      expect(result.toTransaction().rawText, body);
    });

    test(
      'real bank details stay out of description while rawText is retained',
      () {
        const body =
            'PKR 2,035.00 has been debited at 13:09 on 24-Oct-2026 TID:942914, If you have not done this transaction, please inform us at 021111331331';
        final result = parseBody(body);
        expect(result.description, 'Debit transaction');
        expect(result.toTransaction().rawText, body);
        expect(result.description, isNot(contains('942914')));
        expect(result.description, isNot(contains('021111331331')));
      },
    );
  });

  group('CASE G — unrelated SMS', () {
    test('ignores ordinary personal messages', () {
      final result = parseBody(
        'Hi, are you coming to university tomorrow? Please bring the project documents.',
      );

      expect(result.isFinancial, isFalse);
    });
  });

  group('IDs and phone numbers', () {
    test('does not use phone or TID as the amount or description', () {
      final result = parseBody(
        'PKR 3000 has been debited from your account. TID:942914 please inform us at 021111331331',
      );

      expect(result.amount, 3000);
      expect(result.amount, isNot(942914));
      expect(result.amount, isNot(21111331331));
      expect(result.description, isNot('021111331331'));
      expect(result.description, isNot('942914'));
      expect(result.description, isNot('TID:942914'));
    });
  });
}
