require 'rails_helper'

RSpec.describe AutomationRules::ActionService do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account) }
  let(:conversation) { create(:conversation, account: account) }
  let!(:rule) do
    create(:automation_rule, account: account,
                             actions: [
                               { action_name: 'send_webhook_event', action_params: ['https://example.com'] },
                               { action_name: 'send_message', action_params: { message: 'Hello' } }
                             ])
  end

  describe 'attachment authorization for stored actions' do
    before do
      rule.files.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar.png', content_type: 'image/png')
    end

    it 'only sends rule files when stored actions also reference another account attachment' do
      foreign_message = create(:message, :with_attachment)
      foreign_blob = foreign_message.attachments.first.file.blob
      own_blob = rule.files.first.blob
      rule.update!(actions: [{ action_name: 'send_attachment', action_params: [own_blob.id, foreign_blob.id] }])

      described_class.new(rule, account, conversation).perform

      expect(conversation.messages.last.attachments.map { |attachment| attachment.file.blob_id }).to eq([own_blob.id])
    end

    it 'does not send another account attachment when no requested blob belongs to the rule' do
      foreign_message = create(:message, :with_attachment)
      foreign_blob = foreign_message.attachments.first.file.blob
      rule.update!(actions: [{ action_name: 'send_attachment', action_params: [foreign_blob.id] }])

      expect { described_class.new(rule, account, conversation).perform }.not_to change(conversation.messages, :count)
    end

    it 'does not send files belonging to another rule in the same account' do
      other_rule = create(:automation_rule, account: account)
      other_rule.files.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar.png', content_type: 'image/png')
      rule.update!(actions: [{ action_name: 'send_attachment', action_params: [other_rule.files.first.blob_id] }])

      expect { described_class.new(rule, account, conversation).perform }.not_to change(conversation.messages, :count)
    end
  end

  describe '#perform' do
    context 'when actions are defined in the rule' do
      it 'will call the actions' do
        expect(Messages::MessageBuilder).to receive(:new)
        expect(WebhookJob).to receive(:perform_later)
        described_class.new(rule, account, conversation).perform
      end
    end

    describe '#perform with send_attachment action' do
      let(:message_builder) { double }

      before do
        allow(Messages::MessageBuilder).to receive(:new).and_return(message_builder)
        rule.actions.delete_if { |a| a['action_name'] == 'send_message' }
        rule.files.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar.png', content_type: 'image/png')
        rule.save!
        rule.actions << { action_name: 'send_attachment', action_params: [rule.files.first.blob_id] }
      end

      it 'will send attachment' do
        expect(message_builder).to receive(:perform)
        described_class.new(rule, account, conversation).perform
      end

      it 'will not send attachment is conversation is a tweet' do
        twitter_inbox = create(:inbox, channel: create(:channel_twitter_profile, account: account))
        conversation = create(:conversation, inbox: twitter_inbox, additional_attributes: { type: 'tweet' })
        expect(message_builder).not_to receive(:perform)
        described_class.new(rule, account, conversation).perform
      end
    end

    describe '#perform with send_webhook_event action' do
      it 'will send webhook event' do
        expect(rule.actions.pluck('action_name')).to include('send_webhook_event')
        expect(WebhookJob).to receive(:perform_later)
        described_class.new(rule, account, conversation).perform
      end
    end

    describe '#perform with send_message action' do
      let(:message_builder) { double }

      before do
        allow(Messages::MessageBuilder).to receive(:new).and_return(message_builder)
      end

      it 'will send message' do
        expect(rule.actions.pluck('action_name')).to include('send_message')
        expect(message_builder).to receive(:perform)
        described_class.new(rule, account, conversation).perform
      end

      it 'will not send message if conversation is a tweet' do
        expect(rule.actions.pluck('action_name')).to include('send_message')
        twitter_inbox = create(:inbox, channel: create(:channel_twitter_profile, account: account))
        conversation = create(:conversation, inbox: twitter_inbox, additional_attributes: { type: 'tweet' })
        expect(message_builder).not_to receive(:perform)
        described_class.new(rule, account, conversation).perform
      end
    end

    describe '#perform with send_message action carrying buttons' do
      let(:last_message) { conversation.reload.messages.where(message_type: :outgoing).last }

      it 'creates an input_select message with quick reply items and the header' do
        rule = create(:automation_rule, account: account,
                                        actions: [{ action_name: 'send_message',
                                                    action_params: [{ content: 'Pick one', title: 'Header',
                                                                      buttons: [{ title: 'Yes' }, { title: 'No' }] }] }])
        described_class.new(rule, account, conversation).perform

        expect(last_message.content_type).to eq('input_select')
        expect(last_message.content).to eq('Pick one')
        expect(last_message.content_attributes['title']).to eq('Header')
        expect(last_message.content_attributes['items']).to eq(
          [{ 'title' => 'Yes', 'value' => 'Yes' }, { 'title' => 'No', 'value' => 'No' }]
        )
      end

      it 'keeps the uri on every item when all buttons carry a link' do
        rule = create(:automation_rule, account: account,
                                        actions: [{ action_name: 'send_message',
                                                    action_params: [{ content: 'Links', title: 'Header',
                                                                      buttons: [{ title: 'A', url: 'https://a.test/x' },
                                                                                { title: 'B', url: 'https://b.test/y' }] }] }])
        described_class.new(rule, account, conversation).perform

        expect(last_message.content_attributes['items']).to eq(
          [{ 'title' => 'A', 'value' => 'A', 'uri' => 'https://a.test/x' },
           { 'title' => 'B', 'value' => 'B', 'uri' => 'https://b.test/y' }]
        )
      end

      it 'drops the uri from every item when only some buttons carry a link' do
        rule = create(:automation_rule, account: account,
                                        actions: [{ action_name: 'send_message',
                                                    action_params: [{ content: 'Mixed', title: 'Header',
                                                                      buttons: [{ title: 'A', url: 'https://a.test/x' },
                                                                                { title: 'B' }] }] }])
        described_class.new(rule, account, conversation).perform

        expect(last_message.content_attributes['items']).to eq(
          [{ 'title' => 'A', 'value' => 'A' }, { 'title' => 'B', 'value' => 'B' }]
        )
      end

      it 'ignores a url that is not http(s)' do
        rule = create(:automation_rule, account: account,
                                        actions: [{ action_name: 'send_message',
                                                    action_params: [{ content: 'Body', title: 'Header',
                                                                      buttons: [{ title: 'A', url: 'javascript:alert(1)' }] }] }])
        described_class.new(rule, account, conversation).perform

        expect(last_message.content_attributes['items']).to eq([{ 'title' => 'A', 'value' => 'A' }])
      end

      it 'falls back to a plain text message when every label is blank' do
        rule = create(:automation_rule, account: account,
                                        actions: [{ action_name: 'send_message',
                                                    action_params: [{ content: 'Just text', title: 'Header',
                                                                      buttons: [{ title: '  ', url: '' }] }] }])
        described_class.new(rule, account, conversation).perform

        expect(last_message.content_type).to eq('text')
        expect(last_message.content).to eq('Just text')
      end
    end

    describe '#perform with send_email_to_team action' do
      let!(:team) { create(:team, account: account) }

      before do
        rule.actions << { action_name: 'send_email_to_team', action_params: [{ team_ids: [team.id], message: 'Hello' }] }
      end

      it 'will send email to team' do
        expect(TeamNotifications::AutomationNotificationMailer).to receive(:conversation_creation).with(conversation, team, 'Hello').and_call_original
        described_class.new(rule, account, conversation).perform
      end
    end

    describe 'team ownership for stored email actions' do
      let(:foreign_team) { create(:team) }

      before do
        allow(account).to receive(:within_email_rate_limit?).and_return(true)
      end

      it 'does not email another account team from an existing rule' do
        rule.update!(actions: [{ action_name: 'send_email_to_team', action_params: [{ team_ids: [foreign_team.id], message: 'Hello' }] }])
        expect(TeamNotifications::AutomationNotificationMailer).not_to receive(:conversation_creation)
        expect(account).not_to receive(:increment_email_sent_count)

        described_class.new(rule.reload, account, conversation).perform
      end

      it 'only emails own teams when stored ids span accounts' do
        own_team = create(:team, account: account)
        rule.update!(actions: [{ action_name: 'send_email_to_team',
                                 action_params: [{ team_ids: [own_team.id, foreign_team.id], message: 'Hello' }] }])
        delivery = instance_double(ActionMailer::MessageDelivery, deliver_now: true)
        expect(TeamNotifications::AutomationNotificationMailer).to receive(:conversation_creation)
          .with(conversation, own_team, 'Hello').once.and_return(delivery)
        expect(account).to receive(:increment_email_sent_count).once

        described_class.new(rule.reload, account, conversation).perform
      end

      it 'stops before emailing when the account limit is exhausted' do
        own_team = create(:team, account: account)
        rule.update!(actions: [{ action_name: 'send_email_to_team', action_params: [{ team_ids: [own_team.id], message: 'Hello' }] }])
        allow(account).to receive(:within_email_rate_limit?).and_return(false)
        expect(TeamNotifications::AutomationNotificationMailer).not_to receive(:conversation_creation)
        expect(account).not_to receive(:increment_email_sent_count)

        described_class.new(rule.reload, account, conversation).perform
      end
    end

    describe '#perform with remove assignment actions' do
      let!(:team) { create(:team, account: account) }

      before do
        conversation.update!(assignee: agent, team: team)
        rule.actions = [
          { action_name: 'remove_assigned_agent', action_params: [] },
          { action_name: 'remove_assigned_team', action_params: [] }
        ]
        rule.save!
      end

      it 'removes assignee and team from the conversation' do
        described_class.new(rule, account, conversation).perform

        expect(conversation.reload.assignee).to be_nil
        expect(conversation.team).to be_nil
      end
    end

    describe '#perform with assign_team action' do
      let(:team) { create(:team, account: account, allow_auto_assign: false) }

      before do
        conversation.update!(assignee: agent)
        rule.update!(actions: [{ action_name: 'assign_team', action_params: [team.id] }])
      end

      it 'keeps the assignee outside the team when the rule runs on conversation creation' do
        rule.update!(event_name: 'conversation_created')

        described_class.new(rule, account, conversation).perform

        expect(conversation.reload.team).to eq(team)
        expect(conversation.assignee).to eq(agent)
      end

      it 'unassigns the agent outside the team when the rule runs on other events' do
        rule.update!(event_name: 'message_created')

        described_class.new(rule, account, conversation).perform

        expect(conversation.reload.team).to eq(team)
        expect(conversation.assignee).to be_nil
      end
    end

    describe '#perform with send_email_transcript action' do
      before do
        allow(account).to receive(:email_transcript_enabled?).and_return(true)
        allow(account).to receive(:within_email_rate_limit?).and_return(true)
        allow(account).to receive(:increment_email_sent_count).and_return(true)
        rule.actions << { action_name: 'send_email_transcript', action_params: ['contact@example.com, agent@example.com,agent1@example.com'] }
        rule.save
      end

      it 'will send email to transcript to action params emails' do
        mailer = double
        allow(ConversationReplyMailer).to receive(:with).and_return(mailer)
        allow(mailer).to receive(:conversation_transcript).with(conversation, 'contact@example.com')
        allow(mailer).to receive(:conversation_transcript).with(conversation, 'agent@example.com')
        allow(mailer).to receive(:conversation_transcript).with(conversation, 'agent1@example.com')

        described_class.new(rule, account, conversation).perform
        expect(mailer).to have_received(:conversation_transcript).exactly(3).times
      end

      it 'will send email to transcript to contacts' do
        rule.actions = [{ action_name: 'send_email_transcript', action_params: ['{{contact.email}}'] }]
        rule.save

        mailer = double
        allow(ConversationReplyMailer).to receive(:with).and_return(mailer)
        allow(mailer).to receive(:conversation_transcript).with(conversation, conversation.contact.email)

        described_class.new(rule.reload, account, conversation).perform
        expect(mailer).to have_received(:conversation_transcript).exactly(1).times
      end
    end

    describe '#perform with add_label action' do
      before do
        rule.actions << { action_name: 'add_label', action_params: %w[bug feature] }
        rule.save
      end

      it 'will add labels to conversation' do
        described_class.new(rule, account, conversation).perform
        expect(conversation.reload.label_list).to include('bug', 'feature')
      end

      it 'will not duplicate existing labels' do
        conversation.add_labels(['bug'])
        described_class.new(rule, account, conversation).perform
        expect(conversation.reload.label_list.count('bug')).to eq(1)
        expect(conversation.reload.label_list).to include('feature')
      end
    end

    describe '#perform with remove_label action' do
      before do
        conversation.add_labels(%w[bug feature support])
        rule.actions << { action_name: 'remove_label', action_params: %w[bug feature] }
        rule.save
      end

      it 'will remove specified labels from conversation' do
        described_class.new(rule, account, conversation).perform
        expect(conversation.reload.label_list).not_to include('bug', 'feature')
        expect(conversation.reload.label_list).to include('support')
      end

      it 'will not fail if labels do not exist on conversation' do
        conversation.update_labels(['support']) # Remove bug and feature first
        expect { described_class.new(rule, account, conversation).perform }.not_to raise_error
        expect(conversation.reload.label_list).to include('support')
      end
    end

    describe '#perform with add_private_note action' do
      let(:message_builder) { double }

      before do
        allow(Messages::MessageBuilder).to receive(:new).and_return(message_builder)
        rule.actions.delete_if { |a| a['action_name'] == 'send_message' }
        rule.actions << { action_name: 'add_private_note', action_params: ['Note'] }
      end

      it 'will add private note' do
        expect(message_builder).to receive(:perform)
        described_class.new(rule, account, conversation).perform
      end

      it 'will not add note if conversation is a tweet' do
        twitter_inbox = create(:inbox, channel: create(:channel_twitter_profile, account: account))
        conversation = create(:conversation, inbox: twitter_inbox, additional_attributes: { type: 'tweet' })
        expect(message_builder).not_to receive(:perform)
        described_class.new(rule, account, conversation).perform
      end
    end

    describe '#perform with assign_agent action' do
      before do
        create(:inbox_member, inbox: conversation.inbox, user: agent)
        rule.actions << { action_name: 'assign_agent', action_params: ['last_responding_agent'] }
      end

      it 'assigns the conversation to the last responding agent' do
        create(:message, message_type: :outgoing, account: account,
                         inbox: conversation.inbox, conversation: conversation, sender: agent)

        described_class.new(rule, account, conversation).perform

        expect(conversation.reload.assignee).to eq(agent)
      end
    end

    describe '#perform with create_deal action' do
      let(:pipeline) { create(:pipeline, account: account) }
      let(:stage) { create(:stage, pipeline: pipeline) }
      let(:team) { create(:team, account: account) }
      let(:deal_owner) { create(:user, account: account) }

      before do
        create(:team_member, team: team, user: agent)
        conversation.update!(team: team, assignee: agent)
        rule.update!(actions: [{ action_name: 'create_deal', action_params: ["#{pipeline.id}:#{stage.id}:conversation_assignee"] }])
      end

      it 'creates the deal with the conversation assignee' do
        described_class.new(rule, account, conversation).perform

        expect(conversation.reload.deals.first.assignee).to eq(agent)
      end

      context 'when the contact already has an open deal' do
        let!(:deal) do
          create(:deal, account: account, pipeline: pipeline, stage: stage, contact: conversation.contact, assignee: deal_owner)
        end

        it 'hands the conversation to the deal owner when the owner is in the conversation team' do
          create(:team_member, team: team, user: deal_owner)

          described_class.new(rule, account, conversation).perform

          expect(conversation.reload.assignee).to eq(deal_owner)
          expect(deal.reload.assignee).to eq(deal_owner)
          expect(conversation.deals).to contain_exactly(deal)
        end

        it 'hands the deal to the conversation assignee when the owner left the conversation team' do
          described_class.new(rule, account, conversation).perform

          expect(conversation.reload.assignee).to eq(agent)
          expect(deal.reload.assignee).to eq(agent)
        end

        it 'hands the conversation to the deal owner when the conversation has no team and the owner is in the inbox' do
          conversation.update!(team: nil)
          create(:inbox_member, inbox: conversation.inbox, user: deal_owner)

          described_class.new(rule, account, conversation).perform

          expect(conversation.reload.assignee).to eq(deal_owner)
        end

        it 'only links the conversation when the rule does not ask for the conversation assignee' do
          create(:team_member, team: team, user: deal_owner)
          rule.update!(actions: [{ action_name: 'create_deal', action_params: ["#{pipeline.id}:#{stage.id}"] }])

          described_class.new(rule, account, conversation).perform

          expect(conversation.reload.assignee).to eq(agent)
          expect(deal.reload.assignee).to eq(deal_owner)
          expect(conversation.deals).to contain_exactly(deal)
        end
      end
    end

    describe '#perform with assign_team followed by create_deal' do
      let(:inbox) { conversation.inbox }
      let(:pipeline) { create(:pipeline, account: account) }
      let(:stage) { create(:stage, pipeline: pipeline) }
      let(:team) { create(:team, account: account, allow_offline_assignment: true) }
      let(:other_agent) { create(:user, account: account) }
      let(:deal_owner) { create(:user, account: account) }
      let(:queue_key) { format(Redis::Alfred::ROUND_ROBIN_AGENTS, inbox_id: inbox.id) }
      let(:agent_ids) { [agent.id.to_s, other_agent.id.to_s] }

      before do
        [agent, other_agent].each { |user| create(:inbox_member, inbox: inbox, user: user) }
        [agent, other_agent, deal_owner].each { |user| create(:team_member, team: team, user: user) }
        create(:deal, account: account, pipeline: pipeline, stage: stage, contact: conversation.contact, assignee: deal_owner)
        AutoAssignment::InboxRoundRobinService.new(inbox: inbox.reload).reset_queue
        rule.update!(event_name: 'conversation_created', actions: [
                       { action_name: 'assign_team', action_params: [team.id] },
                       { action_name: 'create_deal', action_params: ["#{pipeline.id}:#{stage.id}:conversation_assignee"] }
                     ])
      end

      it 'gives the round robin turn back when the conversation goes to the deal owner' do
        next_in_line = Redis::Alfred.lrange(queue_key).intersection(agent_ids).last

        described_class.new(rule, account, conversation).perform

        expect(conversation.reload.assignee).to eq(deal_owner)
        expect(Redis::Alfred.lrange(queue_key).intersection(agent_ids).last).to eq(next_in_line)
      end

      it 'leaves the queue alone when the conversation already had an assignee' do
        conversation.update!(assignee: agent)
        queue_before = Redis::Alfred.lrange(queue_key)

        described_class.new(rule, account, conversation).perform

        expect(conversation.reload.assignee).to eq(deal_owner)
        expect(Redis::Alfred.lrange(queue_key)).to eq(queue_before)
      end
    end

    describe '#perform with assign_deal_agent action' do
      let(:deal_owner) { create(:user, account: account) }
      let!(:deal) { create(:deal, account: account, contact: conversation.contact, assignee: deal_owner) }
      let(:action_param) { agent.id }

      before do
        rule.update!(actions: [{ action_name: 'assign_deal_agent', action_params: [action_param] }])
      end

      it 'assigns the chosen agent to the open deal' do
        described_class.new(rule, account, conversation).perform
        expect(deal.reload.assignee).to eq(agent)
      end

      context 'when set to the conversation assignee' do
        let(:action_param) { 'conversation_assignee' }

        it 'copies the conversation assignee' do
          conversation.update!(assignee: agent)
          described_class.new(rule, account, conversation).perform
          expect(deal.reload.assignee).to eq(agent)
        end

        it 'keeps the deal assignee when the conversation has no assignee' do
          described_class.new(rule, account, conversation).perform
          expect(deal.reload.assignee).to eq(deal_owner)
        end
      end

      context 'when the user belongs to another account' do
        let(:action_param) { create(:user).id }

        it 'keeps the deal assignee' do
          described_class.new(rule, account, conversation).perform
          expect(deal.reload.assignee).to eq(deal_owner)
        end
      end
    end
  end
end
