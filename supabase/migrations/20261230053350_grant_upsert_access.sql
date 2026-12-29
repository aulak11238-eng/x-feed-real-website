-- Frontend sync uses upserts, which require UPDATE privilege even when the
-- final operation is an insert/delete. RLS remains the row-level guard.

grant select, insert, update, delete on table
  public.profiles,
  public.user_private_state,
  public.communities,
  public.community_members,
  public.posts,
  public.replies,
  public.post_likes,
  public.post_reposts,
  public.post_bookmarks,
  public.reply_likes,
  public.poll_votes,
  public.follows,
  public.scheduled_posts,
  public.conversations,
  public.messages,
  public.notifications
to authenticated;
