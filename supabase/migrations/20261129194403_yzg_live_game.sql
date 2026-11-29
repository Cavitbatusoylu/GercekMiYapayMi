-- Canlı sınıf yarışması: odalar, oyuncular, oylar ve görsel deposu
create table public.yzg_rooms(
  code text primary key check (code ~ '^[A-Z0-9]{4,6}$'),
  state jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create table public.yzg_secrets(
  code text primary key references public.yzg_rooms(code) on delete cascade,
  secret text not null
);
create table public.yzg_players(
  room text not null references public.yzg_rooms(code) on delete cascade,
  id uuid not null,
  name text not null,
  joined_at timestamptz not null default now(),
  primary key(room,id)
);
create table public.yzg_votes(
  room text not null,
  q int not null,
  player uuid not null,
  choice text not null check (choice in ('real','ai','A','B')),
  sure boolean not null default false,
  at timestamptz not null default now(),
  primary key(room,q,player),
  foreign key(room,player) references public.yzg_players(room,id) on delete cascade
);
alter table public.yzg_rooms enable row level security;
alter table public.yzg_secrets enable row level security;
alter table public.yzg_players enable row level security;
alter table public.yzg_votes enable row level security;
create policy yzg_rooms_read on public.yzg_rooms for select to anon, authenticated using (true);
alter publication supabase_realtime add table public.yzg_rooms;

create or replace function public.yzg_create_room(p_code text, p_secret text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_code !~ '^[A-Z0-9]{4,6}$' or length(p_secret) < 20 then raise exception 'bad input'; end if;
  delete from public.yzg_rooms where created_at < now() - interval '2 days';
  insert into public.yzg_rooms(code,state) values (p_code, jsonb_build_object('phase','lobby')) on conflict do nothing;
  if not found then return false; end if;
  insert into public.yzg_secrets(code,secret) values (p_code,p_secret);
  return true;
end $$;

create or replace function public.yzg_set_state(p_code text, p_secret text, p_state jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.yzg_secrets where code=p_code and secret=p_secret) then raise exception 'forbidden'; end if;
  if octet_length(p_state::text) > 300000 then raise exception 'state too large'; end if;
  update public.yzg_rooms set state=p_state, updated_at=now() where code=p_code;
end $$;

create or replace function public.yzg_join(p_code text, p_player uuid, p_name text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n text := left(btrim(coalesce(p_name,'')),24); s jsonb;
begin
  select state into s from public.yzg_rooms where code=upper(p_code);
  if s is null then raise exception 'room not found'; end if;
  if length(n) < 1 then raise exception 'name required'; end if;
  if not exists (select 1 from public.yzg_players where room=upper(p_code) and id=p_player)
     and (select count(*) from public.yzg_players where room=upper(p_code)) >= 120 then raise exception 'room full'; end if;
  insert into public.yzg_players(room,id,name) values (upper(p_code),p_player,n)
    on conflict (room,id) do update set name=excluded.name;
  return s;
end $$;

create or replace function public.yzg_vote(p_code text, p_player uuid, p_q int, p_choice text, p_sure boolean) returns boolean
language plpgsql security definer set search_path = '' as $$
declare s jsonb;
begin
  select state into s from public.yzg_rooms where code=p_code;
  if s is null or s->>'phase' <> 'ask' or (s->>'qi')::int <> p_q then return false; end if;
  if not exists (select 1 from public.yzg_players where room=p_code and id=p_player) then return false; end if;
  insert into public.yzg_votes(room,q,player,choice,sure) values (p_code,p_q,p_player,p_choice,coalesce(p_sure,false))
    on conflict (room,q,player) do update set choice=excluded.choice, sure=excluded.sure, at=now();
  return true;
end $$;

create or replace function public.yzg_host_poll(p_code text, p_secret text, p_q int) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.yzg_secrets where code=p_code and secret=p_secret) then raise exception 'forbidden'; end if;
  return jsonb_build_object(
    'players', coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by joined_at) from public.yzg_players where room=p_code),'[]'::jsonb),
    'votes', coalesce((select jsonb_agg(jsonb_build_object('player',player,'choice',choice,'sure',sure)) from public.yzg_votes where room=p_code and q=p_q),'[]'::jsonb));
end $$;

create or replace function public.yzg_kick(p_code text, p_secret text, p_player uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.yzg_secrets where code=p_code and secret=p_secret) then raise exception 'forbidden'; end if;
  delete from public.yzg_players where room=p_code and id=p_player;
end $$;

revoke all on function public.yzg_create_room(text,text), public.yzg_set_state(text,text,jsonb), public.yzg_join(text,uuid,text), public.yzg_vote(text,uuid,int,text,boolean), public.yzg_host_poll(text,text,int), public.yzg_kick(text,text,uuid) from public;
grant execute on function public.yzg_create_room(text,text), public.yzg_set_state(text,text,jsonb), public.yzg_join(text,uuid,text), public.yzg_vote(text,uuid,int,text,boolean), public.yzg_host_poll(text,text,int), public.yzg_kick(text,text,uuid) to anon, authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('yzg','yzg',true,10485760,array['image/png','image/jpeg','image/webp','image/gif','image/avif','image/svg+xml']);
create policy yzg_upload on storage.objects for insert to anon, authenticated
  with check (bucket_id='yzg' and (storage.foldername(name))[1]='rooms');
