-- LingoChat initial schema.
--
-- Adapted from the backend draft so it matches the iOS modules already in the repo:
--   * profiles.preferred_language stores BCP-47 codes from LanguageCode.normalize /
--     AppLanguage (zh-Hans, en, ru, kk, ar, es). The draft column preferred_lang with
--     "zh" would be rejected by updatePreferredLanguage, which sends "zh-Hans".
--   * messages store version + ciphertext + nonce only. The source-language hint lives
--     inside the encrypted MessageEnvelope, so the server never sees it. The draft's
--     source_lang column is intentionally omitted.
--   * profiles.public_key is the base64-encoded 32-byte X25519 raw public key.
--
-- functions/translate does not read these tables. Its source/target codes are BCP-47
-- and already accept every value allowed in profiles.preferred_language.

-- 用户资料：偏好语言 + 设备公钥（X25519，用于端到端加密）
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null,
  preferred_language text not null default 'en'
    check (preferred_language in ('zh-Hans', 'en', 'ru', 'kk', 'ar', 'es')),
  public_key text not null, -- base64 X25519 rawRepresentation (32 bytes)
  created_at timestamptz not null default now()
);

comment on column public.profiles.public_key is
  'base64-encoded 32-byte X25519 public key (CryptoKit Curve25519.KeyAgreement rawRepresentation)';
comment on column public.profiles.preferred_language is
  'BCP-47 code after LanguageCode.normalize: zh-Hans, en, ru, kk, ar, es';

-- 一对一会话。成员按 uuid 排序后写入，保证同一对用户只有一行。
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  user_a uuid not null,
  user_b uuid not null,
  created_at timestamptz not null default now(),
  constraint conversations_user_a_fkey
    foreign key (user_a) references public.profiles (id) on delete cascade,
  constraint conversations_user_b_fkey
    foreign key (user_b) references public.profiles (id) on delete cascade,
  constraint conversations_ordered_pair check (user_a < user_b),
  constraint conversations_unique_pair unique (user_a, user_b)
);

-- 消息：服务器只存密文。nonce 与 ciphertext 分开存，对应 EncryptedPayload。
-- ciphertext 是 ChaChaPoly 密文 || 16 字节 tag 的 base64；nonce 是 12 字节 nonce 的 base64。
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations (id) on delete cascade,
  sender_id uuid not null references public.profiles (id) on delete cascade,
  version integer not null default 1 check (version >= 1),
  ciphertext text not null,
  nonce text,
  created_at timestamptz not null default now()
);

create index messages_conversation_created_at_idx
  on public.messages (conversation_id, created_at);

comment on column public.messages.ciphertext is
  'base64 ChaChaPoly ciphertext concatenated with the 16-byte tag. No plaintext.';
comment on column public.messages.nonce is
  'base64 12-byte ChaChaPoly nonce. Null only for a future combined-box encoding.';

-- 拉黑。任一方拉黑后，is_blocked_between 拒绝这对用户继续发消息。
create table public.blocks (
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  constraint blocks_not_self check (blocker_id <> blocked_id)
);

create index blocks_blocked_id_idx on public.blocks (blocked_id);

-- 举报（App Store 审核要求）。被举报内容由举报人在本地解密后自愿附上。
-- 客户端 RLS 只允许 insert。审核走 service role，不给登录用户开放 select。
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles (id) on delete cascade,
  reported_id uuid not null references public.profiles (id) on delete cascade,
  message_id uuid references public.messages (id) on delete set null,
  reason text not null,
  plaintext_evidence text,
  created_at timestamptz not null default now()
);

comment on column public.reports.plaintext_evidence is
  'Optional plaintext the reporter attached after decrypting on their device. Not a copy of messages.ciphertext.';

-- 会话列表用的最后一条消息时间。security_invoker 让底层 messages 的 RLS 继续生效。
create view public.conversation_last_message
with (security_invoker = true) as
select conversation_id, max(created_at) as last_message_at
from public.messages
group by conversation_id;

-- ===== 行级安全 =====
alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.blocks enable row level security;
alter table public.reports enable row level security;

create policy "profiles readable by signed-in users" on public.profiles
  for select to authenticated using (true);
create policy "own profile insert" on public.profiles
  for insert to authenticated with check (id = auth.uid());
create policy "own profile update" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

create policy "member reads conversation" on public.conversations
  for select to authenticated using (auth.uid() in (user_a, user_b));
create policy "member creates conversation" on public.conversations
  for insert to authenticated with check (auth.uid() in (user_a, user_b));

create or replace function public.is_member(conv uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.conversations c
    where c.id = conv and auth.uid() in (c.user_a, c.user_b)
  );
$$;

create or replace function public.is_blocked_between(conv uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1
    from public.conversations c
    join public.blocks b
      on (b.blocker_id = c.user_a and b.blocked_id = c.user_b)
      or (b.blocker_id = c.user_b and b.blocked_id = c.user_a)
    where c.id = conv
  );
$$;

revoke all on function public.is_member(uuid) from public;
revoke all on function public.is_blocked_between(uuid) from public;
grant execute on function public.is_member(uuid) to authenticated;
grant execute on function public.is_blocked_between(uuid) to authenticated;

create policy "member reads messages" on public.messages
  for select to authenticated using (public.is_member(conversation_id));
create policy "member sends if not blocked" on public.messages
  for insert to authenticated with check (
    sender_id = auth.uid()
    and public.is_member(conversation_id)
    and not public.is_blocked_between(conversation_id)
  );

create policy "own blocks" on public.blocks
  for all to authenticated
  using (blocker_id = auth.uid())
  with check (blocker_id = auth.uid());

create policy "file report" on public.reports
  for insert to authenticated with check (reporter_id = auth.uid());

revoke all on table public.profiles from anon;
revoke all on table public.conversations from anon;
revoke all on table public.messages from anon;
revoke all on table public.blocks from anon;
revoke all on table public.reports from anon;
revoke all on table public.conversation_last_message from anon;

grant select, insert, update on table public.profiles to authenticated;
grant select, insert on table public.conversations to authenticated;
grant select, insert on table public.messages to authenticated;
grant select, insert, delete on table public.blocks to authenticated;
-- SELECT/DELETE are granted so the client can call list/delete. RLS has no policy for
-- those commands, so a signed-in user still sees and deletes nothing. Review uses the service role.
grant select, insert, delete on table public.reports to authenticated;
grant select on table public.conversation_last_message to authenticated;

-- 实时推送新消息。本地没有 publication 时只记一条 notice，不让迁移失败。
do $$
begin
  alter publication supabase_realtime add table public.messages;
exception
  when duplicate_object then
    null;
  when undefined_object then
    raise notice 'supabase_realtime publication not found; enable Realtime for public.messages';
end $$;
