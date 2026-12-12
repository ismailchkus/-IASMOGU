-- Extend the existing chats/chat_members model for group conversations.
-- Existing direct messages are preserved and remain identified by chat_id IS NULL.
ALTER TABLE public.messages
    ADD COLUMN IF NOT EXISTS chat_id bigint REFERENCES public.chats(id) ON DELETE CASCADE;

ALTER TABLE public.messages
    ALTER COLUMN receiver_id DROP NOT NULL;

CREATE INDEX IF NOT EXISTS messages_chat_id_created_at_idx
    ON public.messages (chat_id, created_at);

-- Realtime events are required for chats to update without a page reload.
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime'
    ) THEN
        RAISE EXCEPTION 'Supabase Realtime publication was not found';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = 'messages'
    ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
    END IF;
END
$$;

-- Replace legacy permissive read/send policies with conversation-scoped policies.
DROP POLICY IF EXISTS "Users can send messages." ON public.messages;
DROP POLICY IF EXISTS "Users can view own messages." ON public.messages;

DROP POLICY IF EXISTS messages_select_conversation ON public.messages;
CREATE POLICY messages_select_conversation
    ON public.messages FOR SELECT TO authenticated
    USING (
        (chat_id IS NULL AND (sender_id = auth.uid() OR receiver_id = auth.uid()))
        OR (
            chat_id IS NOT NULL
            AND public.is_chat_member(chat_id)
            AND EXISTS (
                SELECT 1 FROM public.chats c
                WHERE c.id = messages.chat_id AND c.is_group IS TRUE
            )
        )
    );

DROP POLICY IF EXISTS messages_insert_direct ON public.messages;
CREATE POLICY messages_insert_direct
    ON public.messages FOR INSERT TO authenticated
    WITH CHECK (
        chat_id IS NULL
        AND sender_id = auth.uid()
        AND receiver_id IS NOT NULL
    );

DROP POLICY IF EXISTS messages_insert_group ON public.messages;
CREATE POLICY messages_insert_group
    ON public.messages FOR INSERT TO authenticated
    WITH CHECK (
        chat_id IS NOT NULL
        AND receiver_id IS NULL
        AND sender_id = auth.uid()
        AND public.is_chat_member(chat_id)
        AND EXISTS (
            SELECT 1 FROM public.chats c
            WHERE c.id = messages.chat_id AND c.is_group IS TRUE
        )
    );
