-- 2N ✦ Natal Netflix — rode tudo no SQL Editor do Supabase

-- ========== TABELAS ==========
create table public.profiles(
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null check (char_length(username) between 2 and 32),
  avatar text check (avatar in ('noel','biscoito','boneco','rena','duende')),
  is_admin boolean not null default false,
  recipient text,                       -- nome do destinatário (só admins)
  created_at timestamptz not null default now()
);
create unique index profiles_username_key on public.profiles (lower(username));

create table public.letters(            -- cartas privadas (1 linha por destinatário)
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete cascade,
  recipient text not null,
  body text not null default '' check (char_length(body) <= 5000),
  image_path text,
  edited boolean not null default false,
  created_at timestamptz not null default now(),
  check (body <> '' or image_path is not null)
);
create index on public.letters(recipient);
create index on public.letters(sender_id);

create table public.posts(              -- mural público
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null default '' check (char_length(body) <= 1800),
  file_path text, file_type text, file_name text,
  edited boolean not null default false,
  created_at timestamptz not null default now(),
  check (body <> '' or file_path is not null)
);
create index on public.posts(created_at desc);

-- ========== PERFIL AUTOMÁTICO AO CRIAR CONTA ==========
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles(id, username, avatar)
  values (new.id, trim(new.raw_user_meta_data->>'username'), nullif(new.raw_user_meta_data->>'avatar',''));
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create function public.is_admin() returns boolean
language sql stable security definer set search_path = public as
$$ select coalesce((select is_admin from public.profiles where id = auth.uid()), false) $$;

create function public.my_recipient() returns text
language sql stable security definer set search_path = public as
$$ select recipient from public.profiles where id = auth.uid() and is_admin $$;

-- ========== RLS ==========
alter table public.profiles enable row level security;
alter table public.letters  enable row level security;
alter table public.posts    enable row level security;

-- profiles: todos leem; cada um só muda o próprio ícone (is_admin nunca é editável pelo site)
create policy profiles_read on public.profiles for select using (true);
create policy profiles_update_own on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());
revoke update on public.profiles from anon, authenticated;
grant update(avatar) on public.profiles to authenticated;

-- letters: só remetente e o admin destinatário enxergam
create policy letters_select on public.letters for select to authenticated
  using (sender_id = auth.uid() or recipient = public.my_recipient());
create policy letters_insert on public.letters for insert to authenticated
  with check (sender_id = auth.uid() and exists
    (select 1 from public.profiles p where p.is_admin and p.recipient = letters.recipient));
create policy letters_update on public.letters for update to authenticated
  using (sender_id = auth.uid()) with check (sender_id = auth.uid());
create policy letters_delete on public.letters for delete to authenticated
  using (sender_id = auth.uid());
revoke update on public.letters from anon, authenticated;
grant update(body, image_path, edited) on public.letters to authenticated;

-- posts: todos leem; autor ou admin edita/apaga
create policy posts_select on public.posts for select to anon, authenticated using (true);
create policy posts_insert on public.posts for insert to authenticated with check (author_id = auth.uid());
create policy posts_update on public.posts for update to authenticated
  using (author_id = auth.uid() or public.is_admin())
  with check (author_id = auth.uid() or public.is_admin());
create policy posts_delete on public.posts for delete to authenticated
  using (author_id = auth.uid() or public.is_admin());
revoke update on public.posts from anon, authenticated;
grant update(body, file_path, file_type, file_name, edited) on public.posts to authenticated;

-- ========== STORAGE ==========
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('mural',   'mural',   true,  10485760, null),          -- público, até 10 MB
  ('letters', 'letters', false, 5242880,  array['image/*'])  -- privado, até 5 MB
on conflict (id) do nothing;

create policy mural_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'mural' and (storage.foldername(name))[1] = auth.uid()::text);
create policy mural_delete on storage.objects for delete to authenticated
  using (bucket_id = 'mural' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

create policy letters_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'letters' and (storage.foldername(name))[1] = auth.uid()::text);
create policy letters_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'letters' and (
    (storage.foldername(name))[1] = auth.uid()::text
    or exists (select 1 from public.letters l
               where l.image_path = storage.objects.name and l.recipient = public.my_recipient())));
create policy letters_obj_delete on storage.objects for delete to authenticated
  using (bucket_id = 'letters' and (storage.foldername(name))[1] = auth.uid()::text);

-- atualização em tempo real do mural
alter publication supabase_realtime add table public.posts;

-- ========== ADMINS (rode DEPOIS de criar as 4 contas pelo site) ==========
-- Os nomes de "recipient" precisam ser iguais às opções do formulário.
update public.profiles set is_admin = true, recipient = 'Alysson'  where lower(username) = 'bigodin de toddy';
update public.profiles set is_admin = true, recipient = 'Igor'     where lower(username) = 'bigor';
update public.profiles set is_admin = true, recipient = 'Vô Brian' where lower(username) = 'vô brian';
update public.profiles set is_admin = true, recipient = 'Tia Jojo' where lower(username) = 'tia jojo';
