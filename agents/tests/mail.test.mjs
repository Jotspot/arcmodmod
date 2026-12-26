import assert from "node:assert/strict";
import { test } from "node:test";
import { isOpenMail } from "../window/mail.mjs";

test("an open email is told from a list of them", () => {
  for (const address of [
    "https://mail.google.com/mail/u/0/#inbox/FMfcgzQXJszLQbZkVqFhWzpTnNwrSxBd", "https://mail.google.com/mail/u/1/#search/from%3Aann/FMfcgzQXJszLQbZkVqFhWzpTnNwrSxBd", "https://mail.google.com/mail/u/0/#inbox/18c2f0a1b2c3d4e5",
  ]) assert.equal(isOpenMail(address), true, address);
  for (const address of [
    "https://mail.google.com/mail/u/0/#inbox", "https://mail.google.com/mail/u/0/#search/a+long+search", "https://mail.google.com/chat/u/0/#chat/dm/abc", "https://outlook.live.com/mail/0/inbox/id/AQMkADAw", "https://mail.proton.me/u/0/inbox/4Yf2bK1mQz8xR7vT3wPnLg==",
    "http://mail.google.com/mail/u/0/#inbox/FMfcgzQXJszLQbZkVqFhWzpTnNwrSxBd", "https://mail.google.com.evil.com/mail/u/0/#inbox/FMfcgzQXJszLQbZkVqFhWzpTnNwrSxBd", "https://app.fastmail.com/mail/Inbox/", "about:blank", "",
  ]) assert.equal(isOpenMail(address), false, address);
});
