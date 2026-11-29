export const GENDERS = [
  { value: 'female', label: 'Female' },
  { value: 'male', label: 'Male' },
  { value: 'non_binary', label: 'Non-binary' },
  { value: 'prefer_not_to_say', label: 'Prefer not to say' },
];

export const STATUSES = [
  { value: 'dating', label: 'Dating' },
  { value: 'in_a_relationship', label: 'In a relationship' },
  { value: 'long_distance', label: 'Long distance' },
  { value: 'engaged', label: 'Engaged' },
  { value: 'married', label: 'Married' },
];

export const USERNAME_RE = /^[a-z][a-z0-9_.]{2,19}$/;
export const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
