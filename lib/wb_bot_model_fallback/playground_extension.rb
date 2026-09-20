# frozen_string_literal: true

module ::WbBotModelFallback
  # Playground#reply_to — общий путь ответа бота: личные диалоги, упоминания и автоматизации
  # (Playground.reply_to_post). Модель ответа берётся из bot.model, поэтому на один ответ бот
  # подменяется копией с запасной моделью и после ответа возвращается.
  #
  # О переходе на облегчённую версию и о возврате на основную пользователю говорит плашка в начале
  # ответа. Она дописывается тем же revise с skip_revision, которым Discourse AI сам завершает ответ:
  # без пометки «изменено», а в историю для модели (цепочку вызовов) не попадает.
  module PlaygroundExtension
    def reply_to(post, **kwargs, &blk)
      return super if !SiteSetting.wb_bot_model_fallback_enabled

      original_bot = @bot
      selector = Selector.new(post: post, current_model: original_bot&.model)
      target = selector.fallback_model

      if target
        @bot =
          DiscourseAi::Agents::Bot.as(
            original_bot.bot_user,
            agent: original_bot.agent,
            model: target,
          )
      end

      reply = ForeignReasoning.with_model(@bot&.model&.id) { super }
      notice = Notice.add(reply, selector, switched: target.present?)

      # В журнал идут только события: переход на облегчённую версию и возврат на основную. Раньше
      # строка писалась на каждый ответ запасной модели — за сутки это десятки строк на пятерых.
      if selector.switched?
        Rails.logger.info(
          "[wb-bot-model-fallback] event=switch topic=#{post.topic_id} post=#{post.id} " \
            "user=#{post.user_id} answers=#{selector.primary_answers_in_window} " \
            "threshold=#{SiteSetting.wb_bot_model_fallback_daily_answers} " \
            "until_ttl=#{selector.latch_ttl}s model #{original_bot.model.id} -> #{target.id}",
        )
      elsif notice == :return
        Rails.logger.info(
          "[wb-bot-model-fallback] event=return topic=#{post.topic_id} post=#{post.id} " \
            "user=#{post.user_id} model=#{@bot&.model&.id}",
        )
      end

      reply
    ensure
      @bot = original_bot if original_bot
    end
  end
end
