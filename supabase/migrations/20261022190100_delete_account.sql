-- 账号删除（App Store 审核指南 5.1.1(v)）。
-- 删除 auth.users 后，profiles 以及挂在它上面的会话、密文、拉黑、举报随外键级联清除。
-- 界面入口由 Core/Moderation / Settings 负责；客户端只调用这个 RPC。

create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function public.delete_my_account() from public;
grant execute on function public.delete_my_account() to authenticated;
