-- Stand için bireysel test: desteler, sonuçlar, günlük sıralama
create table public.yzg_decks(
  id text primary key check (id ~ '^[A-Z0-9]{4,8}$'),
  title text not null default '',
  count int not null default 10,
  items jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create table public.yzg_deck_secrets(
  id text primary key references public.yzg_decks(id) on delete cascade,
  secret text not null
);
create table public.yzg_results(
  id bigint generated always as identity primary key,
  deck text not null references public.yzg_decks(id) on delete cascade,
  token text not null,
  name text,
  correct int not null,
  total int not null,
  score int not null,
  ms int not null default 0,
  answers jsonb not null default '[]'::jsonb,
  day date not null default ((now() at time zone 'Europe/Istanbul')::date),
  created_at timestamptz not null default now()
);
create index yzg_results_deck_day on public.yzg_results(deck, day, score desc);
alter table public.yzg_decks enable row level security;
alter table public.yzg_deck_secrets enable row level security;
alter table public.yzg_results enable row level security;
create policy yzg_decks_read on public.yzg_decks for select to anon, authenticated using (true);

create or replace function public.yzg_publish_deck(p_id text, p_secret text, p_title text, p_count int, p_items jsonb) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_id !~ '^[A-Z0-9]{4,8}$' or length(p_secret) < 20 or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) > 300 or octet_length(p_items::text) > 900000 then raise exception 'bad input'; end if;
  if exists (select 1 from public.yzg_decks where id=p_id) then
    if not exists (select 1 from public.yzg_deck_secrets where id=p_id and secret=p_secret) then raise exception 'forbidden'; end if;
    update public.yzg_decks set title=left(coalesce(p_title,''),80), count=greatest(1,least(p_count,30)), items=p_items, updated_at=now() where id=p_id;
  else
    insert into public.yzg_decks(id,title,count,items) values (p_id,left(coalesce(p_title,''),80),greatest(1,least(p_count,30)),p_items);
    insert into public.yzg_deck_secrets(id,secret) values (p_id,p_secret);
  end if;
  return true;
end $$;

create or replace function public.yzg_submit_result(p_deck text, p_correct int, p_total int, p_score int, p_ms int, p_answers jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_tok text := replace(gen_random_uuid()::text,'-',''); v_day date := (now() at time zone 'Europe/Istanbul')::date;
  v_all int; v_lower int; v_rank int; v_today int;
begin
  if not exists (select 1 from public.yzg_decks where id=p_deck) then raise exception 'deck not found'; end if;
  if p_total < 1 or p_total > 30 or p_correct < 0 or p_correct > p_total or p_score < 0 or p_score > p_total*300
     or jsonb_typeof(p_answers) <> 'array' or jsonb_array_length(p_answers) <> p_total then raise exception 'bad input'; end if;
  insert into public.yzg_results(deck,token,correct,total,score,ms,answers) values (p_deck,v_tok,p_correct,p_total,p_score,greatest(0,coalesce(p_ms,0)),p_answers) returning id into v_id;
  select count(*), count(*) filter (where score < p_score) into v_all, v_lower from public.yzg_results where deck=p_deck and id<>v_id;
  select count(*) into v_today from public.yzg_results where deck=p_deck and day=v_day;
  select 1+count(*) into v_rank from public.yzg_results where deck=p_deck and day=v_day and id<>v_id and (score>p_score or (score=p_score and ms<p_ms));
  return jsonb_build_object('id',v_id,'token',v_tok,'others',v_all,'better',case when v_all=0 then null else round(100.0*v_lower/v_all) end,'rank',v_rank,'today',v_today);
end $$;

create or replace function public.yzg_name_result(p_id bigint, p_token text, p_name text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare n text := left(btrim(coalesce(p_name,'')),20);
begin
  if length(n) < 1 then return false; end if;
  update public.yzg_results set name=n where id=p_id and token=p_token;
  return found;
end $$;

create or replace function public.yzg_deck_board(p_deck text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_day date := (now() at time zone 'Europe/Istanbul')::date;
begin
  return jsonb_build_object(
    'top', coalesce((select jsonb_agg(t) from (select id,name,score,correct,total from public.yzg_results where deck=p_deck and day=v_day and name is not null order by score desc, ms asc limit 10) t),'[]'::jsonb),
    'today', (select count(*) from public.yzg_results where deck=p_deck and day=v_day),
    'avg', (select round(avg(100.0*correct/total)) from public.yzg_results where deck=p_deck and day=v_day),
    'all', (select count(*) from public.yzg_results where deck=p_deck),
    'items', coalesce((select jsonb_object_agg(k, jsonb_build_array(n, ok)) from (
        select a->>'id' k, count(*) n, count(*) filter (where (a->>'ok')::boolean) ok
        from public.yzg_results r, jsonb_array_elements(r.answers) a where r.deck=p_deck group by 1) s),'{}'::jsonb));
end $$;

create or replace function public.yzg_delete_result(p_deck text, p_secret text, p_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.yzg_deck_secrets where id=p_deck and secret=p_secret) then raise exception 'forbidden'; end if;
  update public.yzg_results set name=null where deck=p_deck and id=p_id;
end $$;

revoke all on function public.yzg_publish_deck(text,text,text,int,jsonb), public.yzg_submit_result(text,int,int,int,int,jsonb), public.yzg_name_result(bigint,text,text), public.yzg_deck_board(text), public.yzg_delete_result(text,text,bigint) from public;
grant execute on function public.yzg_publish_deck(text,text,text,int,jsonb), public.yzg_submit_result(text,int,int,int,int,jsonb), public.yzg_name_result(bigint,text,text), public.yzg_deck_board(text), public.yzg_delete_result(text,text,bigint) to anon, authenticated;

drop policy yzg_upload on storage.objects;
create policy yzg_upload on storage.objects for insert to anon, authenticated
  with check (bucket_id='yzg' and (storage.foldername(name))[1] in ('rooms','decks'));
