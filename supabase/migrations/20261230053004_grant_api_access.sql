-- Grant Data API table privileges. RLS policies from the initial migration
-- still decide which rows each role can access.

grant usage on schema public to anon, authenticated;

grant select on table
  public.profiles,
  public.communities,
  public.community_members,
  public.posts,
  public.replies,
  public.post_likes,
  public.post_reposts,
  public.reply_likes,
  public.poll_votes,
  public.follows
to anon;

grant select, insert, update on table public.profiles to authenticated;
grant select, insert, update, delete on table public.user_private_state to authenticated;
grant select, insert, update, delete on table public.communities to authenticated;
grant select, insert, delete on table public.community_members to authenticated;
grant select, insert, update, delete on table public.posts to authenticated;
grant select, insert, update, delete on table public.replies to authenticated;
grant select, insert, delete on table public.post_likes to authenticated;
grant select, insert, delete on table public.post_reposts to authenticated;
grant select, insert, delete on table public.post_bookmarks to authenticated;
grant select, insert, delete on table public.reply_likes to authenticated;
grant select, insert, update, delete on table public.poll_votes to authenticated;
grant select, insert, delete on table public.follows to authenticated;
grant select, insert, update, delete on table public.scheduled_posts to authenticated;
grant select, insert, update on table public.conversations to authenticated;
grant select, insert, update, delete on table public.messages to authenticated;
grant select, update on table public.notifications to authenticated;

grant execute on function public.is_handle_available(text) to anon, authenticated;
grant execute on function public.ensure_profile(text, text) to authenticated;
grant execute on function public.increment_post_views(text) to anon, authenticated;
grant execute on function public.get_or_create_conversation(uuid) to authenticated;
