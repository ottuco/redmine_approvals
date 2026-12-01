// The demo people of plugins/approvals/test/e2e_seed.rb (fictional; the password exists only in the
// throwaway demo database of the test app).
export const PASSWORD = 'demo-pass-123';

export const USERS = {
  sara: { login: 'sara', name: 'Sara Khan' }, // requester, manages the project settings
  omar: { login: 'omar', name: 'Omar Haddad' }, // approver
  lina: { login: 'lina', name: 'Lina Saleh' }, // approver
  karim: { login: 'karim', name: 'Karim Aziz' }, // developer
  nadia: { login: 'nadia', name: 'Nadia Farah' }, // spare approver
} as const;

export type UserKey = keyof typeof USERS;

export const PROJECT = 'payments-demo';
export const PARALLEL_PROJECT = 'engineering-demo'; // same people and locks as PROJECT, but all approvers are asked at once
export const OTHER_PROJECT = 'internal-tools';
