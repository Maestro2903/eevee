# Security

Eevee can read files, draft email and messages, propose commands, and click in an app you allow, so security reports matter.

Please report problems privately through [GitHub's security advisories](https://github.com/Maestro2903/eevee/security/advisories/new), not in a public issue. Say what you did, what happened, and what you expected.

Of most interest:

- Anything that sends or runs something without the user's approval
- Clicking or typing outside the app the user allowed, or past the second approval
- Reading a file that `computer.py` should block
- Reaching the brain's local server from a web page or another app
- Getting past the pairing or the encryption between an iPhone and the Mac, or a phone doing something outside its list, such as opening files or a terminal it wasn't given on the Mac
- Using the Google sign-in on the relay without its key, or from a phone it isn't turned on for, or an email or invitation going out without a yes
- An iPhone getting the Mac's keys without being given them there, or keeping them after they were taken back, or a key going to any address but its own company's
- A file sent from an iPhone landing anywhere but `~/Eevee/From iPhone`, or replacing one that's there
- Starting or reading a cloud job without being the Mac or a phone it lists
- An update being installed that wasn't signed with Eevee's own key, or that is older than what is there
- The Cloudflare token reaching a phone, an AI, a log or a box on Cloudflare
- Eevee's browser opening an address the user didn't give and no search found, or sending a form without a yes
- A routine doing more than it may, such as sending or changing something while nobody is there
- A connected service making a change without a yes
- Text from a web page, an email or a file changing what Eevee is allowed to do
- Keys, or a WhatsApp or Instagram session, appearing in a log, an argument or another file

You'll get an answer within a week. Fixes go into the newest release, and older ones aren't changed, so check that you have the newest first.
