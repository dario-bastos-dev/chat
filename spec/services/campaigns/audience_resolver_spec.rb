require 'rails_helper'

describe Campaigns::AudienceResolver do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:vip) { create(:label, account: account) }
  let(:pipeline) { create(:pipeline, account: account) }
  let(:proposal) { create(:stage, pipeline: pipeline, position: 1) }
  let(:negotiation) { create(:stage, pipeline: pipeline, position: 2) }
  let(:won) { create(:stage, pipeline: pipeline, position: 3, stage_type: 'done') }

  let(:vip_in_proposal) { create(:contact, account: account) }
  let(:vip_without_deal) { create(:contact, account: account) }
  let(:regular_in_proposal) { create(:contact, account: account) }
  let(:regular_in_negotiation) { create(:contact, account: account) }
  let(:regular_won) { create(:contact, account: account) }

  before do
    vip_in_proposal.update_labels([vip.title])
    vip_without_deal.update_labels([vip.title])
    create(:deal, account: account, contact: vip_in_proposal, pipeline: pipeline, stage: proposal)
    create(:deal, account: account, contact: regular_in_proposal, pipeline: pipeline, stage: proposal)
    create(:deal, account: account, contact: regular_in_negotiation, pipeline: pipeline, stage: negotiation)
    create(:deal, account: account, contact: regular_won, pipeline: pipeline, stage: won)
  end

  def resolver(**args)
    described_class.new(account: account, inbox_id: inbox.id, **args)
  end

  describe '#contacts' do
    it 'reaches nobody when neither labels nor stages are selected' do
      expect(resolver(label_ids: [], stage_ids: []).contacts).to be_empty
    end

    it 'reaches every contact with the label when only labels are selected' do
      expect(resolver(label_ids: [vip.id]).contacts).to contain_exactly(vip_in_proposal, vip_without_deal)
    end

    it 'reaches every contact with a deal in any of the stages when only stages are selected' do
      expect(resolver(stage_ids: [proposal.id, negotiation.id]).contacts)
        .to contain_exactly(vip_in_proposal, regular_in_proposal, regular_in_negotiation)
    end

    it 'reaches contacts whose deal is in a closing stage, since the stage already implies the status' do
      expect(resolver(stage_ids: [won.id]).contacts).to contain_exactly(regular_won)
    end

    it 'reaches only contacts matching both a label and a stage when both are selected' do
      expect(resolver(label_ids: [vip.id], stage_ids: [proposal.id]).contacts).to contain_exactly(vip_in_proposal)
    end

    it 'lists a contact with several deals in the selected stages only once' do
      create(:deal, account: account, contact: regular_in_proposal, pipeline: pipeline, stage: negotiation)

      expect(resolver(stage_ids: [proposal.id, negotiation.id]).contacts.count).to eq(3)
    end

    it 'reaches nobody instead of the whole stage when the selected labels no longer exist' do
      deleted_label_id = vip.id
      vip.destroy!

      expect(resolver(label_ids: [deleted_label_id], stage_ids: [proposal.id]).contacts).to be_empty
    end

    it 'ignores stages of another account' do
      other_account = create(:account)
      other_pipeline = create(:pipeline, account: other_account)
      other_stage = create(:stage, pipeline: other_pipeline)
      create(:deal, account: other_account, pipeline: other_pipeline, stage: other_stage)

      expect(resolver(stage_ids: [other_stage.id]).contacts).to be_empty
    end

    context 'when limited to the leads of one agent' do
      let(:agent) { create(:user, account: account) }
      let(:colleague) { create(:user, account: account) }

      it 'reaches only contacts whose deal in the selected stage is assigned to the agent' do
        create(:deal, account: account, contact: vip_without_deal, pipeline: pipeline, stage: proposal, assignee: agent)
        create(:deal, account: account, pipeline: pipeline, stage: proposal, assignee: colleague)

        expect(resolver(stage_ids: [proposal.id], assignee_id: agent.id).contacts).to contain_exactly(vip_without_deal)
      end

      it 'requires the same deal to be in the stage and assigned to the agent' do
        create(:deal, account: account, contact: regular_in_proposal, pipeline: pipeline, stage: negotiation, assignee: agent)

        expect(resolver(stage_ids: [proposal.id], assignee_id: agent.id).contacts).to be_empty
      end

      it 'reaches a closed deal of the agent when its stage is selected' do
        create(:deal, account: account, contact: vip_without_deal, pipeline: pipeline, stage: won, assignee: agent)

        expect(resolver(stage_ids: [won.id], assignee_id: agent.id).contacts).to contain_exactly(vip_without_deal)
      end

      it 'reaches only labeled contacts with an open deal of the agent when no stage is selected' do
        closed_lead = create(:contact, account: account)
        colleague_lead = create(:contact, account: account)
        [closed_lead, colleague_lead].each { |contact| contact.update_labels([vip.title]) }
        create(:deal, account: account, contact: vip_without_deal, pipeline: pipeline, stage: proposal, assignee: agent)
        create(:deal, account: account, contact: closed_lead, pipeline: pipeline, stage: won, assignee: agent)
        create(:deal, account: account, contact: colleague_lead, pipeline: pipeline, stage: proposal, assignee: colleague)

        expect(resolver(label_ids: [vip.id], assignee_id: agent.id).contacts).to contain_exactly(vip_without_deal)
      end

      it 'still reaches nobody when neither labels nor stages are selected' do
        create(:deal, account: account, pipeline: pipeline, stage: proposal, assignee: agent)

        expect(resolver(assignee_id: agent.id).contacts).to be_empty
      end
    end
  end

  describe '#conversations' do
    let!(:open_in_proposal) { create(:conversation, account: account, inbox: inbox, contact: regular_in_proposal, status: :open) }
    let!(:vip_open_in_proposal) { create(:conversation, account: account, inbox: inbox, contact: vip_in_proposal, status: :open) }

    before do
      create(:conversation, account: account, inbox: inbox, contact: regular_in_negotiation, status: :open)
      create(:conversation, account: account, inbox: inbox, contact: regular_in_proposal, status: :resolved)
      create(:conversation, account: account, inbox: create(:inbox, account: account), contact: regular_in_proposal, status: :open)
      vip_open_in_proposal.update_labels([vip.title])
    end

    it 'reaches the open conversations of the inbox whose contact has a deal in the stage' do
      expect(resolver(target_type: 'conversations', stage_ids: [proposal.id]).recipients)
        .to contain_exactly(open_in_proposal, vip_open_in_proposal)
    end

    it 'intersects the conversation labels with the stage of its contact' do
      expect(resolver(target_type: 'conversations', label_ids: [vip.id], stage_ids: [proposal.id]).recipients)
        .to contain_exactly(vip_open_in_proposal)
    end

    it 'follows the owner of the deal instead of the owner of the conversation' do
      agent = create(:user, account: account)
      vip_in_proposal.deals.first.update!(assignee: agent)
      open_in_proposal.update!(assignee: agent)

      expect(resolver(target_type: 'conversations', stage_ids: [proposal.id], assignee_id: agent.id).recipients)
        .to contain_exactly(vip_open_in_proposal)
    end
  end

  describe '.for_campaign' do
    it 'reads the labels, stages and target from the campaign audience' do
      campaign = create(:campaign, account: account, inbox: create(:inbox, account: account),
                                   audience: [{ type: 'Target', value: 'contacts' },
                                              { type: 'Label', id: vip.id },
                                              { type: 'Stage', id: proposal.id }])

      expect(described_class.for_campaign(campaign.reload).recipients).to contain_exactly(vip_in_proposal)
    end

    it 'follows a lead to its new owner until the campaign is sent' do
      agent = create(:user, account: account)
      deal = vip_in_proposal.deals.first
      deal.update!(assignee: agent)
      campaign = create(:campaign, account: account, inbox: create(:inbox, account: account),
                                   audience: [{ type: 'Stage', id: proposal.id }, { type: 'Assignee', id: agent.id }])
      expect(described_class.for_campaign(campaign.reload).recipients).to contain_exactly(vip_in_proposal)

      deal.update!(assignee: create(:user, account: account))

      expect(described_class.for_campaign(campaign).recipients).to be_empty
    end
  end
end
