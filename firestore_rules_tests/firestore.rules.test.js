import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import test, { before, beforeEach, after } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  deleteField,
  deleteDoc,
  doc,
  getDoc,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
} from 'firebase/firestore';

const here = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(here, '..');
let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-financeai-rules',
    firestore: {
      rules: await readFile(path.join(projectRoot, 'firestore.rules'), 'utf8'),
    },
  });
});

beforeEach(async () => env.clearFirestore());
after(async () => env.cleanup());

const owner = (uid = 'user-a') => env.authenticatedContext(uid).firestore();
const userPath = (uid, suffix = '') => `users/${uid}${suffix ? `/${suffix}` : ''}`;
const ts = (iso = '2026-11-20T12:00:00.000Z') => Timestamp.fromDate(new Date(iso));

function profile(overrides = {}) {
  return {
    name: 'FinanceAI User',
    email: 'owner@example.com',
    createdAt: serverTimestamp(),
    ...overrides,
  };
}

function transaction(overrides = {}) {
  return {
    amount: 1250.5,
    description: 'Grocery store',
    category: 'Food',
    date: ts(),
    type: 'expense',
    source: 'manual',
    categorySource: 'user',
    merchant: null,
    rawText: null,
    importFingerprint: null,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...overrides,
  };
}

function budget(overrides = {}) {
  return {
    category: 'Food',
    limit: 25000,
    month: 11,
    year: 2026,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...overrides,
  };
}

function goal(overrides = {}) {
  return {
    name: 'Emergency fund',
    targetAmount: 100000,
    initialSavedAmount: 0,
    targetDate: ts('2027-11-20T00:00:00.000Z'),
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...overrides,
  };
}

function contribution(overrides = {}) {
  return {
    amount: 500,
    contributedAt: ts(),
    createdAt: serverTimestamp(),
    ...overrides,
  };
}

function notification(overrides = {}) {
  return {
    notificationId: 'expense%3Atx-1',
    category: 'expense',
    eventType: 'expense_recorded',
    title: 'Expense recorded',
    body: 'Amount: PKR 1,250.50',
    createdAt: serverTimestamp(),
    readAt: null,
    deduplicationKey: 'expense:tx-1',
    context: { transactionId: 'tx-1' },
    ...overrides,
  };
}

test('requires authentication and isolates every user path by UID', async () => {
  const path = userPath('user-a', 'transactions/tx-1');
  await assertFails(setDoc(doc(env.unauthenticatedContext().firestore(), path), transaction()));
  await assertFails(setDoc(doc(owner('user-b'), path), transaction()));
  await assertSucceeds(setDoc(doc(owner(), path), transaction()));
  await assertFails(getDoc(doc(owner('user-b'), path)));
});

test('allows profile create, supported updates, and optional preference removal', async () => {
  const ref = doc(owner(), userPath('user-a'));
  await assertSucceeds(setDoc(ref, profile()));
  await assertSucceeds(updateDoc(ref, { name: 'Updated Name' }));
  await assertSucceeds(updateDoc(ref, { investmentRiskPreference: 'medium' }));
  await assertSucceeds(updateDoc(ref, { investmentRiskPreference: deleteField() }));
  await assertFails(updateDoc(ref, { email: 'changed@example.com' }));
  await assertFails(updateDoc(ref, { createdAt: ts() }));
});

test('allows updates to an existing profile with the optional risk preference', async () => {
  const path = userPath('user-a');
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), path), {
      name: 'FinanceAI User',
      email: 'owner@example.com',
      createdAt: ts(),
      investmentRiskPreference: 'medium',
    });
  });
  await assertSucceeds(updateDoc(doc(owner(), path), { name: 'Updated Name' }));
});

test('rejects malformed profiles and unexpected fields', async () => {
  const db = owner();
  const missingEmail = profile();
  delete missingEmail.email;
  await assertFails(setDoc(doc(db, userPath('user-a')), missingEmail));
  await assertFails(setDoc(doc(db, userPath('user-a')), profile({ name: '   ' })));
  await assertFails(setDoc(doc(db, userPath('user-a')), profile({ email: '' })));
  await assertFails(setDoc(doc(db, userPath('user-a')), profile({ name: 17 })));
  await assertFails(setDoc(doc(db, userPath('user-a')), profile({ isAdmin: true })));
  await assertFails(setDoc(doc(db, userPath('user-a')), profile({ investmentRiskPreference: 'very-high' })));
});

test('accepts manual, CSV, SMS, expense, income, optional nulls, and supported legacy transaction categories', async () => {
  const db = owner();
  const cases = [
    transaction(),
    transaction({ type: 'income', category: 'Salary', source: 'manual' }),
    transaction({ source: 'csv', categorySource: 'pending', importFingerprint: 'csv-fp', rawText: 'CSV memo' }),
    transaction({ source: 'sms', category: 'Transfer', categorySource: 'ai', rawText: 'SMS transaction text' }),
    transaction({ category: 'Education' }),
    transaction({ type: 'income', category: 'Refund' }),
  ];
  for (const [i, record] of cases.entries()) {
    await assertSucceeds(setDoc(doc(db, userPath('user-a', `transactions/tx-${i}`)), record));
  }
});

test('rejects invalid transaction values and fields while allowing valid updates and deletion', async () => {
  const db = owner();
  const ref = doc(db, userPath('user-a', 'transactions/tx-1'));
  await assertFails(setDoc(ref, transaction({ amount: -1 })));
  await assertFails(setDoc(ref, transaction({ amount: 0 })));
  await assertFails(setDoc(ref, transaction({ amount: '100' })));
  await assertFails(setDoc(ref, transaction({ amount: Number.POSITIVE_INFINITY })));
  await assertFails(setDoc(ref, transaction({ amount: Number.NaN })));
  const missingDescription = transaction();
  delete missingDescription.description;
  await assertFails(setDoc(ref, missingDescription));
  await assertFails(setDoc(ref, transaction({ category: 3 })));
  await assertFails(setDoc(ref, transaction({ type: 'transfer' })));
  await assertFails(setDoc(ref, transaction({ source: 'bank' })));
  await assertFails(setDoc(ref, transaction({ categorySource: 'model' })));
  await assertFails(setDoc(ref, transaction({ date: '2026-11-20' })));
  await assertFails(setDoc(ref, transaction({ unexpected: true })));
  await assertSucceeds(setDoc(ref, transaction()));
  await assertSucceeds(updateDoc(ref, {
    amount: 1300,
    updatedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(ref, { createdAt: ts(), updatedAt: serverTimestamp() }));
  await assertSucceeds(deleteDoc(ref));
});

test('supports existing legacy transactions with custom categories and omitted optional fields', async () => {
  const db = owner();
  const legacyCustom = userPath('user-a', 'transactions/legacy-custom-category');
  const legacyModuleOne = userPath('user-a', 'transactions/legacy-no-type');
  await env.withSecurityRulesDisabled(async (context) => {
    const adminDb = context.firestore();
    await setDoc(doc(adminDb, legacyCustom), {
      amount: 1250,
      description: 'Legacy record',
      category: 'Old merchant class',
      date: ts(),
      type: 'expense',
      source: 'manual',
      categorySource: 'user',
      updatedAt: ts(),
    });
    await setDoc(doc(adminDb, legacyModuleOne), {
      amount: 900,
      description: 'Older expense record',
      category: 'Food',
      date: ts(),
      updatedAt: ts(),
    });
  });

  await assertSucceeds(updateDoc(doc(db, legacyCustom), {
    amount: 1300,
    updatedAt: serverTimestamp(),
  }));
  await assertSucceeds(updateDoc(doc(db, legacyModuleOne), {
    type: 'expense',
    source: 'manual',
    categorySource: 'user',
    updatedAt: serverTimestamp(),
  }));
});

test('validates budgets, legacy categories, fixed period fields, and immutable creation time', async () => {
  const db = owner();
  const ref = doc(db, userPath('user-a', 'budgets/2026_11_Food'));
  await assertSucceeds(setDoc(ref, budget()));
  await assertSucceeds(updateDoc(ref, { limit: 30000, updatedAt: serverTimestamp() }));
  await assertFails(updateDoc(ref, { month: 12, updatedAt: serverTimestamp() }));
  await assertFails(updateDoc(ref, { createdAt: ts(), limit: 30000, updatedAt: serverTimestamp() }));
  await assertFails(setDoc(doc(db, userPath('user-a', 'budgets/bad-limit')), budget({ limit: -1 })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'budgets/infinite-limit')), budget({ limit: Number.POSITIVE_INFINITY })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'budgets/string-limit')), budget({ limit: '25000' })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'budgets/bad-month')), budget({ month: 13 })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'budgets/bad-year')), budget({ year: 2101 })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'budgets/bad-fields')), budget({ extra: true })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'budgets/unknown-legacy')), budget({ category: 'Old merchant class' })));
  for (const [i, category] of ['Education', 'Transfer', 'Uncategorized'].entries()) {
    const legacyPath = userPath('user-a', `budgets/legacy-${i}`);
    await assertSucceeds(setDoc(doc(db, legacyPath), budget({ category })));
    await env.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), legacyPath), {
        category,
        limit: 20000,
        month: 11,
        year: 2026,
        createdAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      });
    });
    await assertSucceeds(updateDoc(doc(db, legacyPath), {
      limit: 22000,
      updatedAt: serverTimestamp(),
    }));
  }
});

test('validates goals, optional categories, past-date edits, and immutable creation time', async () => {
  const db = owner();
  const ref = doc(db, userPath('user-a', 'goals/g1'));
  await assertSucceeds(setDoc(ref, goal({ category: null })));
  await assertSucceeds(updateDoc(ref, {
    targetDate: ts('2020-01-01T00:00:00.000Z'),
    updatedAt: serverTimestamp(),
  }));
  await assertSucceeds(updateDoc(ref, {
    name: 'Updated past-date goal',
    updatedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(ref, { createdAt: ts(), updatedAt: serverTimestamp() }));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/bad-target')), goal({ targetAmount: 0 })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/bad-saved')), goal({ initialSavedAmount: -1 })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/infinite-target')), goal({ targetAmount: Number.POSITIVE_INFINITY })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/nan-saved')), goal({ initialSavedAmount: Number.NaN })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/bad-name')), goal({ name: '  ' })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/bad-date')), goal({ targetDate: 'tomorrow' })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/bad-fields')), goal({ savedTotal: 20 })));
  await assertSucceeds(setDoc(doc(db, userPath('user-a', 'goals/no-category')), goal()));
});

test('validates contribution create, delete, and immutable operation policy', async () => {
  const db = owner();
  const ref = doc(db, userPath('user-a', 'goals/g1/contributions/c1'));
  await assertFails(setDoc(ref, contribution()));
  await assertSucceeds(setDoc(doc(db, userPath('user-a', 'goals/g1')), goal()));
  await assertSucceeds(setDoc(ref, contribution()));
  await assertFails(setDoc(
    doc(owner('user-b'), userPath('user-a', 'goals/g1/contributions/cross-user')),
    contribution(),
  ));
  await assertFails(setDoc(
    doc(db, userPath('user-a', 'goals/missing-parent/contributions/orphan')),
    contribution(),
  ));
  await assertSucceeds(setDoc(
    doc(owner('user-b'), userPath('user-b', 'goals/g2')),
    goal(),
  ));
  await assertFails(setDoc(
    doc(db, userPath('user-a', 'goals/g2/contributions/other-owner-goal')),
    contribution(),
  ));
  await assertFails(setDoc(
    doc(env.unauthenticatedContext().firestore(), userPath('user-a', 'goals/g1/contributions/unauthenticated')),
    contribution(),
  ));
  await assertFails(updateDoc(ref, { amount: 600 }));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/g1/contributions/bad')), contribution({ amount: -1 })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/g1/contributions/infinite')), contribution({ amount: Number.POSITIVE_INFINITY })));
  await assertFails(setDoc(doc(db, userPath('user-a', 'goals/g1/contributions/bad-date')), contribution({ contributedAt: 'today' })));
  await assertSucceeds(deleteDoc(ref));
});

test('preserves notification creation/read rules and rejects prohibited changes', async () => {
  const db = owner();
  const ref = doc(db, userPath('user-a', 'notifications/expense%3Atx-1'));
  await assertSucceeds(setDoc(ref, notification()));
  await assertFails(updateDoc(ref, { title: 'Changed', readAt: serverTimestamp() }));
  await assertSucceeds(updateDoc(ref, { readAt: serverTimestamp() }));
  await assertFails(updateDoc(ref, { readAt: serverTimestamp() }));
  await assertFails(deleteDoc(ref));
  await assertFails(setDoc(doc(db, userPath('user-a', 'notifications/bad')), notification({
    notificationId: 'bad', eventType: 'budget_100',
  })));
});

test('preserves notification preference shape, ownership, and no-delete rule', async () => {
  const db = owner();
  const ref = doc(db, userPath('user-a', 'notificationSettings/preferences'));
  const settings = {
    expenseNotifications: true,
    budgetNotifications: true,
    goalReminders: true,
    unusualSpendingAlerts: true,
  };
  await assertSucceeds(setDoc(ref, settings));
  await assertSucceeds(updateDoc(ref, { budgetNotifications: false }));
  await assertFails(updateDoc(ref, { extra: true }));
  await assertFails(deleteDoc(ref));
  await assertFails(setDoc(doc(owner('user-b'), userPath('user-a', 'notificationSettings/preferences')), settings));
});

test('FE5 restore-shaped writes follow the existing owner-scoped schema', async () => {
  const db = owner();
  const profileRef = doc(db, userPath('user-a'));
  const transactionRef = doc(db, userPath('user-a', 'transactions/restore-tx'));
  const budgetRef = doc(db, userPath('user-a', 'budgets/restore-budget'));
  const goalRef = doc(db, userPath('user-a', 'goals/restore-goal'));
  const contributionRef = doc(
    db,
    userPath('user-a', 'goals/restore-goal/contributions/restore-contribution'),
  );
  const preferencesRef = doc(
    db,
    userPath('user-a', 'notificationSettings/preferences'),
  );

  await assertSucceeds(setDoc(profileRef, profile()));
  await assertSucceeds(setDoc(transactionRef, transaction({
    source: 'csv',
    categorySource: 'user',
    merchant: null,
    rawText: null,
    importFingerprint: null,
  })));
  await assertSucceeds(setDoc(budgetRef, budget()));
  await assertSucceeds(setDoc(goalRef, goal({ category: 'Emergency Fund' })));
  await assertSucceeds(setDoc(contributionRef, contribution()));
  await assertSucceeds(setDoc(preferencesRef, {
    expenseNotifications: true,
    budgetNotifications: true,
    goalReminders: true,
    unusualSpendingAlerts: true,
  }));

  const restoredTransaction = await getDoc(transactionRef);
  assert.equal(restoredTransaction.data().source, 'csv');
  const restoredContribution = await getDoc(contributionRef);
  assert.equal(restoredContribution.data().amount, 500);
});
