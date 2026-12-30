-- Server-side scheduled publishing with pg_cron.
-- The scheduled row id is reused as the post id, making retries idempotent.

alter table public.scheduled_posts
  add column if not exists published_post_id text,
  add column if not exists publish_attempts int not null default 0,
  add column if not exists last_error text,
  add column if not exists updated_at timestamptz not null default now();

drop trigger if exists trg_scheduled_posts_updated_at on public.scheduled_posts;
create trigger trg_scheduled_posts_updated_at
  before update on public.scheduled_posts
  for each row execute function public.set_updated_at();

create index if not exists idx_scheduled_due_unpublished
  on public.scheduled_posts (publish_at, created_at)
  where published_at is null;

create extension if not exists pg_cron;

create or replace function public.publish_due_scheduled_posts(p_limit int default 100)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  v_published int := 0;
  v_media jsonb;
  v_poll jsonb;
  v_quote_id text;
  v_community_id text;
  v_reply_permission text;
  v_existing_author uuid;
  v_duration_ms bigint;
begin
  for r in
    select s.id, s.user_id, s.payload, s.publish_at, pr.handle as author_handle
    from public.scheduled_posts s
    join public.profiles pr on pr.id = s.user_id
    where s.published_at is null
      and s.publish_at <= now()
      and pr.suspended_at is null
    order by s.publish_at asc, s.created_at asc
    limit greatest(1, least(coalesce(p_limit, 100), 500))
    for update of s skip locked
  loop
    begin
      update public.scheduled_posts
      set publish_attempts = publish_attempts + 1, last_error = null
      where id = r.id;

      if jsonb_typeof(r.payload -> 'mediaList') = 'array'
         and jsonb_array_length(r.payload -> 'mediaList') > 0 then
        v_media := r.payload -> 'mediaList';
      elsif jsonb_typeof(r.payload -> 'media') = 'object' then
        v_media := jsonb_build_array(r.payload -> 'media');
      else
        v_media := '[]'::jsonb;
      end if;

      v_poll := null;
      if jsonb_typeof(r.payload -> 'poll') = 'object'
         and jsonb_typeof(r.payload #> '{poll,options}') = 'array'
         and jsonb_array_length(r.payload #> '{poll,options}') >= 2 then
        v_duration_ms := coalesce(
          nullif(r.payload #>> '{poll,durationMs}', '')::bigint,
          86400000
        );
        v_duration_ms := greatest(60000, least(v_duration_ms, 2592000000));
        select jsonb_build_object(
          'options', coalesce(jsonb_agg(
            jsonb_build_object('text', left(
              case when jsonb_typeof(opt) = 'object'
                   then coalesce(opt ->> 'text', '')
                   else trim(both '"' from opt::text) end,
              100))), '[]'::jsonb),
          'endsAt', floor(extract(epoch from (now() + (v_duration_ms || ' milliseconds')::interval)) * 1000),
          'durationMs', v_duration_ms
        ) into v_poll
        from jsonb_array_elements(r.payload #> '{poll,options}') as opt;
      end if;

      v_quote_id := nullif(r.payload ->> 'quoteId', '');
      if v_quote_id is not null and not exists (
        select 1 from public.posts q
        where q.id = v_quote_id and q.deleted_at is null
          and q.moderation_hidden_at is null
      ) then
        v_quote_id := null;
      end if;

      v_community_id := nullif(r.payload ->> 'communityId', '');
      if v_community_id is not null and not exists (
        select 1 from public.communities c where c.id = v_community_id
      ) then
        v_community_id := null;
      end if;

      v_reply_permission := coalesce(nullif(r.payload ->> 'replyTo', ''), 'everyone');
      if v_reply_permission not in ('everyone', 'following', 'mentioned') then
        v_reply_permission := 'everyone';
      end if;

      insert into public.posts (
        id, author_id, author_handle, body, media, poll, location,
        quote_post_id, community_id, reply_permission, view_count, created_at
      ) values (
        r.id,
        r.user_id,
        r.author_handle,
        left(coalesce(r.payload ->> 'text', ''), 4000),
        v_media,
        v_poll,
        left(coalesce(r.payload ->> 'location', ''), 100),
        v_quote_id,
        v_community_id,
        v_reply_permission,
        0,
        now()
      )
      on conflict (id) do nothing;

      select author_id into v_existing_author from public.posts where id = r.id;
      if v_existing_author is distinct from r.user_id then
        update public.scheduled_posts
        set published_at = now(),
            published_post_id = null,
            last_error = 'post id already belongs to another author'
        where id = r.id;
        continue;
      end if;

      update public.scheduled_posts
      set published_at = now(), published_post_id = r.id, last_error = null
      where id = r.id and published_at is null;

      insert into public.notifications (user_id, actor_id, actor_handle, type, text, post_id)
      values (r.user_id, null, null, 'system',
              'โพสต์ที่ตั้งเวลาไว้เผยแพร่แล้ว', r.id);

      v_published := v_published + 1;
    exception when others then
      update public.scheduled_posts
      set last_error = left(sqlerrm, 500)
      where id = r.id;
    end;
  end loop;
  return v_published;
end;
$$;

revoke execute on function public.publish_due_scheduled_posts(int)
  from public, anon, authenticated;

-- Idempotent named job: replace any previous definition of this job only.
do $$
begin
  if exists (select 1 from cron.job where jobname = 'xfeed-publish-scheduled-posts') then
    perform cron.unschedule('xfeed-publish-scheduled-posts');
  end if;
  perform cron.schedule(
    'xfeed-publish-scheduled-posts',
    '* * * * *',
    'select public.publish_due_scheduled_posts(100);'
  );
end;
$$;
