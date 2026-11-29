// Terms & Conditions, Privacy Policy, Community Guidelines, Grievance
// Redressal and Disclaimers, shown in-app (app/legal.tsx).
// Built from "SNICKYLINK LEGALITIES.docx" (IT Act 2000, IT Intermediary
// Rules 2021, SPDI Rules 2011, DPDP Act 2023, Consumer Protection Act 2019).
// Must be reviewed by a qualified Indian lawyer before public launch.
// When this text changes, bump TERMS_VERSION in src/api.ts so every user
// accepts the new version once.

// TODO before public launch: fill these in (left empty on purpose).
export const LEGAL_CONTACT = {
  company: '',          // registered company name, e.g. "XYZ Private Limited"
  address: '',          // registered office address
  grievanceOfficer: '', // name of the Grievance Officer
  email: '',            // grievance / privacy email
};

export const LEGAL_UPDATED = '28 November 2026';

const who = () => LEGAL_CONTACT.company || 'SnickyLink';
const contactLine = () =>
  LEGAL_CONTACT.email
    ? `Email: ${LEGAL_CONTACT.email}`
    : 'Contact details of the Grievance Officer will be published here before public launch. Until then, use Profile → Legal & Safety → Grievance to reach us from inside the app.';

export type LegalDoc = {
  key: string;
  title: string;
  e: string;
  intro: string;
  sections: { h: string; p: string[] }[];
};

export const LEGAL_DOCS = (): LegalDoc[] => [
  {
    key: 'terms',
    title: 'Terms of Service',
    e: '📜',
    intro: `These Terms are an agreement between you and ${who()} ("SnickyLink", "we"). By creating an account or using the app you accept them. If you do not agree, please do not use SnickyLink.`,
    sections: [
      {
        h: '1. Who can use SnickyLink',
        p: [
          'You must be 18 years or older. SnickyLink is not meant for minors, and we close accounts we believe belong to someone under 18.',
          'You must give true information when you sign up and keep your password safe. You are responsible for activity on your account.',
          'One person, one account. Do not create accounts for someone else or pretend to be someone else.',
        ],
      },
      {
        h: '2. What SnickyLink is',
        p: [
          'SnickyLink is a couples game: you and your partner get small activities ("SNICKS"), complete them together, confirm each other and earn XP, streaks, levels and badges.',
          'XP, levels, pillars, leagues and badges show game progress only. They are not a measurement, diagnosis or judgement of your relationship, and SnickyLink is not therapy or counselling.',
          'Every SNICK is optional. Do only what you are both comfortable with. Never do a SNICK that puts you or anyone else at risk, breaks a law, or involves a person outside your couple without their consent.',
        ],
      },
      {
        h: '3. Pairing',
        p: [
          'A couple space is created when one partner shares a code and the other joins. Both partners must agree to be paired.',
          'Either partner can leave a couple space. Shared couple content may stay visible to the other partner as described in the Privacy Policy.',
        ],
      },
      {
        h: '4. Your content',
        p: [
          'You own the photos, messages and posts you add ("your content"). You give SnickyLink a limited licence to store, process and show your content only to run the app for you (for example, showing a photo to your partner or showing a community post you chose to publish).',
          'Do not upload content that is illegal, sexually explicit, hateful, harassing, defamatory, violent, or that shows another person without their consent. See the Community Guidelines.',
          'We may remove content or suspend accounts that break these Terms or the law, and we act on valid orders from courts or government authorities.',
        ],
      },
      {
        h: '5. Rewards',
        p: [
          'XP, levels, badges, diamonds and leagues are in-app rewards with no cash value. They cannot be sold, transferred or exchanged for money.',
          'There is no entry fee and no cash prize. If paid features or sponsored rewards are added later, they will come with their own terms, pricing and refund policy shown before you pay.',
        ],
      },
      {
        h: '6. Acceptable use',
        p: [
          'Do not misuse the app: no hacking, scraping, spamming, reverse engineering, automated accounts, or attempts to read another couple\'s private data.',
          'Do not use SnickyLink to stalk, monitor, pressure or control a partner. Confirmation of a SNICK is always voluntary.',
        ],
      },
      {
        h: '7. Availability and changes',
        p: [
          'We work to keep SnickyLink running but cannot promise it will always be available or error-free. Features, SNICKS and rewards may change.',
          'If we change these Terms in a meaningful way we will ask you to accept the new version in the app.',
        ],
      },
      {
        h: '8. Liability',
        p: [
          'You take part in SNICKS at your own discretion. To the extent allowed by law, SnickyLink is not liable for indirect or consequential losses, or for what users do offline.',
          'Nothing in these Terms limits rights you have under the Consumer Protection Act, 2019 or other law that cannot be limited.',
        ],
      },
      {
        h: '9. Ending your account',
        p: [
          'You can stop using SnickyLink at any time and ask us to delete your account (see Privacy Policy → Your rights).',
          'We may suspend or close accounts that break these Terms, put others at risk, or where the law requires it.',
        ],
      },
      {
        h: '10. Law and disputes',
        p: [
          'These Terms are governed by the laws of India. Please contact the Grievance Officer first; we try to resolve every issue quickly.',
        ],
      },
    ],
  },
  {
    key: 'privacy',
    title: 'Privacy Policy',
    e: '🔒',
    intro: 'We collect only what SnickyLink needs to work, we say why, and we never sell your personal data.',
    sections: [
      {
        h: '1. What we collect and why',
        p: [
          'Account: username, email, password (stored hashed by our auth provider) — to create and secure your account.',
          'Age confirmation (18+) and acceptance of these terms — to keep minors off the platform and record your consent.',
          'Gender and relationship status (optional to change later) — only to personalise SNICKS. Never shown publicly or used for ranking.',
          'Couple data: team name, couple picture, city (optional) — to run your couple space and the optional Local leaderboard.',
          'Game data: SNICKS offered, started, completed and confirmed, XP, streaks, levels — the core game.',
          'Photos and notes you add to a SNICK, a memory or a post — only when you choose to add them.',
          'Chat: messages are end-to-end encrypted on your phones with your couple\'s secret phrase. We store the encrypted message and delivery metadata (time, sender, read status), not the readable text.',
          'Device and usage events (screens opened, buttons used, app version) — to fix bugs and improve the app. These are linked to your account, not sold or shared for advertising.',
        ],
      },
      {
        h: '2. What we do not collect',
        p: [
          'We do not read your private chats to verify SNICKS, and we never ask for screenshots of private conversations.',
          'We do not track your location continuously. The city you type is optional.',
          'We do not sell personal data, and we do not show third-party advertising based on your data.',
        ],
      },
      {
        h: '3. Who can see what',
        p: [
          'Your partner sees your couple space: SNICKS, confirmations, photos added to SNICKS, memories, calendar and chat.',
          'Other couples see only what you choose to share: community posts you publish, and — if you turn on "Show us on leaderboards" — your team name, picture, level and XP. Real names and emails are never shown.',
          'Our service providers (cloud database, storage and hosting) process data only on our instructions to run the app.',
        ],
      },
      {
        h: '4. Storage and security',
        p: [
          'Data is stored with our cloud provider with encryption in transit (TLS) and at rest. Access inside SnickyLink is limited to people who need it, and admin actions are logged.',
          'Private photos are served through access-controlled links, not permanent public links.',
        ],
      },
      {
        h: '5. How long we keep data',
        p: [
          'Account and game data: while your account is active. Disappearing chat messages are removed after the time you chose.',
          'When you delete your account we delete or anonymise your personal data within a reasonable period, except where the law requires us to keep it.',
        ],
      },
      {
        h: '6. Requests from authorities',
        p: [
          'We follow lawful orders under Indian law. We can provide account data and metadata we hold. We cannot provide readable chat content, because end-to-end encryption means we do not have it.',
        ],
      },
      {
        h: '7. Your rights',
        p: [
          'You can see and update your profile in the app, withdraw consent, and ask us to correct or delete your data, or to tell you what we hold. Contact the Grievance Officer to make a request.',
          'Withdrawing consent may mean some features stop working (for example, without an account the game cannot run).',
        ],
      },
      {
        h: '8. Children',
        p: [
          'SnickyLink is for adults (18+). We do not knowingly collect data from anyone under 18 and delete such accounts when we learn of them.',
        ],
      },
    ],
  },
  {
    key: 'community',
    title: 'Community Guidelines',
    e: '🤍',
    intro: 'Community is optional and opt-in. It is here for inspiration, not competition. Keep it kind.',
    sections: [
      {
        h: 'Do',
        p: [
          'Share moments you are both happy to share. Ask your partner before posting anything about them.',
          'Cheer other couples on. React, don\'t judge.',
        ],
      },
      {
        h: 'Don\'t',
        p: [
          'No nudity or sexual content, no content involving minors — ever.',
          'No harassment, hate, threats, bullying, or shaming of any person or couple.',
          'No photos or details of people outside your couple without their consent. No sharing of anyone\'s private information (phone, address, chats).',
          'No spam, ads, scams, or content you don\'t have the rights to (copyright).',
          'No content that encourages self-harm, violence or anything illegal.',
        ],
      },
      {
        h: 'Reporting and action',
        p: [
          'Use Report on any post, or block a couple, to tell us about a problem. Reports are reviewed by our team.',
          'We may remove content and warn, suspend or close accounts. Content involving intimate images shared without consent is removed as a priority (within 24 hours of a complaint).',
        ],
      },
    ],
  },
  {
    key: 'grievance',
    title: 'Grievance Redressal',
    e: '📮',
    intro: 'As required by the Information Technology (Intermediary Guidelines and Digital Media Ethics Code) Rules, 2021.',
    sections: [
      {
        h: 'Grievance Officer',
        p: [
          LEGAL_CONTACT.grievanceOfficer ? `Name: ${LEGAL_CONTACT.grievanceOfficer}` : 'Name: to be published before public launch.',
          contactLine(),
          LEGAL_CONTACT.address ? `Address: ${LEGAL_CONTACT.address}` : '',
        ].filter(Boolean),
      },
      {
        h: 'Timelines',
        p: [
          'We acknowledge every complaint within 24 hours and aim to resolve it within 15 days.',
          'Complaints about content showing a person in a sexual or intimate way without consent, or impersonation, are acted on within 24 hours.',
          'We comply with orders from a court or an authorised government agency within the time the law requires.',
        ],
      },
      {
        h: 'What to include',
        p: [
          'Your username, what happened, a link or description of the post/couple involved, and what you would like us to do.',
        ],
      },
    ],
  },
  {
    key: 'disclaimer',
    title: 'Disclaimers',
    e: 'ℹ️',
    intro: 'Plain words about what SnickyLink is — and isn\'t.',
    sections: [
      {
        h: 'Game progress, not relationship science',
        p: [
          'The four pillars (Communication, Emotional Connection, Efforts, Trust), XP, levels and streaks describe progress in the game. They do not measure, score or predict the health of your relationship and are not psychological or medical advice.',
          'If you are going through something hard, please talk to a qualified professional. In an emergency in India call 112.',
        ],
      },
      {
        h: 'Rewards',
        p: [
          'All rewards are cosmetic (XP, badges, diamonds, levels) with no cash value. There are no cash prizes and no paid entry to leagues.',
        ],
      },
      {
        h: 'Your safety comes first',
        p: [
          'Skip any SNICK that doesn\'t feel right. Never let the app be used to pressure a partner.',
        ],
      },
    ],
  },
];
