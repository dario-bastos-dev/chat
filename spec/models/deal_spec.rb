# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Deal do
  let(:account) { create(:account) }
  let(:pipeline) { create(:pipeline, :with_stages, account: account) }
  let(:stages) { pipeline.stages.ordered.to_a }
  let(:entry_stage) { stages[0] }
  let(:active_stage) { stages[1] }
  let(:done_stage) { stages[2] }
  let(:closed_stage) { stages[3] }
  let(:contact) { create(:contact, account: account) }

  def build_deal(stage: nil, **attrs)
    create(:deal, account: account, pipeline: pipeline, stage: stage || entry_stage, contact: contact, **attrs)
  end

  describe 'associations' do
    it { is_expected.to belong_to(:account) }
    it { is_expected.to belong_to(:pipeline) }
    it { is_expected.to belong_to(:stage) }
    it { is_expected.to belong_to(:contact) }
    it { is_expected.to belong_to(:assignee).optional }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:title) }

    it 'rejects a negative value' do
      expect(build_deal.tap { |deal| deal.value = -1 }).not_to be_valid
    end

    it 'rejects a stage from another pipeline' do
      other_stage = create(:stage, pipeline: create(:pipeline, account: account))
      deal = build_deal
      deal.stage = other_stage
      deal.pipeline = pipeline

      expect(deal).not_to be_valid
    end
  end

  describe 'status derived from stage_type' do
    it 'marks the deal as won when moved to a done stage' do
      deal = build_deal
      deal.update!(stage: done_stage)

      expect(deal.reload).to have_attributes(status: 'won')
      expect(deal.won_at).to be_present
    end

    it 'marks the deal as lost when moved to a closed stage' do
      deal = build_deal
      deal.update!(stage: closed_stage)

      expect(deal.reload).to have_attributes(status: 'lost')
      expect(deal.lost_at).to be_present
    end

    it 'reopens the deal when moved back to an active stage' do
      deal = build_deal(stage: done_stage)
      deal.update!(stage: active_stage)

      expect(deal.reload).to have_attributes(status: 'open', won_at: nil, lost_at: nil)
    end
  end

  describe '#move_to_stage!' do
    it 'dispatches deal.stage_changed exactly once' do
      deal = build_deal
      events = []
      allow(Rails.configuration.dispatcher).to receive(:dispatch) { |name, *| events << name }

      deal.move_to_stage!(active_stage)

      expect(events.count('deal.stage_changed')).to eq(1)
    end

    it 'refreshes last_activity_at' do
      deal = build_deal
      deal.update_columns(last_activity_at: 5.days.ago)

      expect { deal.move_to_stage!(active_stage) }
        .to(change { deal.reload.last_activity_at })
    end
  end

  describe '#rotting?' do
    it 'is false when the stage has no rotting_days' do
      stage = create(:stage, pipeline: pipeline, rotting_days: nil)
      expect(build_deal(stage: stage, last_activity_at: 1.year.ago)).not_to be_rotting
    end

    it 'is true past the stage threshold' do
      stage = create(:stage, pipeline: pipeline, rotting_days: 3)
      expect(build_deal(stage: stage, last_activity_at: 10.days.ago)).to be_rotting
    end

    it 'is false within the threshold' do
      stage = create(:stage, pipeline: pipeline, rotting_days: 30)
      expect(build_deal(stage: stage, last_activity_at: 2.days.ago)).not_to be_rotting
    end
  end

  describe '#cached_label_list_array' do
    it 'reads the labels from the cache column' do
      deal = build_deal
      deal.update!(label_list: %w[urgente vip])

      expect(deal.reload.cached_label_list_array).to contain_exactly('urgente', 'vip')
    end

    it 'returns an empty array when there are no labels' do
      expect(build_deal.cached_label_list_array).to eq([])
    end
  end

  describe 'update event payload' do
    # previous_changes carrega o BigDecimal de `value`, que o Sidekiq recusa.
    it 'serialises changed attributes to native JSON types' do
      deal = build_deal(value: 100)
      payload = nil
      allow(Rails.configuration.dispatcher).to receive(:dispatch) do |name, _ts, data|
        payload = data if name == 'deal.updated'
      end

      deal.update!(value: 250)

      expect(payload[:changed_attributes]['value'].map(&:class)).not_to include(BigDecimal)
    end
  end

  describe 'assignee changed event' do
    let(:agent) { create(:user, account: account) }
    let(:assigner) { create(:user, account: account) }
    let(:events) { [] }

    before do
      allow(Rails.configuration.dispatcher).to receive(:dispatch) do |name, _ts, data|
        events << data if name == 'deal.assignee_changed'
      end
    end

    it 'is notifiable when someone else assigns the deal' do
      deal = build_deal
      Current.user = assigner

      deal.update!(assignee: agent)

      expect(events.size).to eq(1)
      expect(events.first).to include(deal: deal, notifiable_assignee_change: true, performed_by: assigner)
    ensure
      Current.reset
    end

    it 'is notifiable when the system assigns the deal' do
      deal = build_deal

      deal.update!(assignee: agent)

      expect(events.first[:notifiable_assignee_change]).to be(true)
    end

    it 'is notifiable when the deal is created already assigned to someone else' do
      Current.user = assigner

      build_deal(assignee: agent)

      expect(events.first[:notifiable_assignee_change]).to be(true)
    ensure
      Current.reset
    end

    it 'is not notifiable when the agent assigns the deal to themselves' do
      deal = build_deal
      Current.user = agent

      deal.update!(assignee: agent)

      expect(events.first[:notifiable_assignee_change]).to be(false)
    ensure
      Current.reset
    end

    it 'is not notifiable when the assignee is removed' do
      deal = build_deal(assignee: agent)
      events.clear

      deal.update!(assignee: nil)

      expect(events.first[:notifiable_assignee_change]).to be(false)
    end

    it 'is not notifiable for imported deals' do
      deal = build(:deal, account: account, pipeline: pipeline, stage: entry_stage, contact: contact, assignee: agent)
      deal.skip_assignee_notification = true

      deal.save!

      expect(events.first[:notifiable_assignee_change]).to be(false)
    end

    it 'is not dispatched when the assignee does not change' do
      deal = build_deal(assignee: agent)
      events.clear

      deal.update!(title: 'Renamed')

      expect(events).to be_empty
    end
  end

  describe '.sorted_by' do
    it 'puts the most recent activity first and deals without activity last' do
      idle = build_deal.tap { |deal| deal.update!(last_activity_at: 5.days.ago) }
      never = build_deal.tap { |deal| deal.update!(last_activity_at: nil) }
      busy = build_deal.tap { |deal| deal.update!(last_activity_at: 1.hour.ago) }

      expect(described_class.sorted_by('last_activity_at_desc')).to eq([busy, idle, never])
    end

    it 'puts deals idle the longest first, starting with those without activity' do
      idle = build_deal.tap { |deal| deal.update!(last_activity_at: 5.days.ago) }
      never = build_deal.tap { |deal| deal.update!(last_activity_at: nil) }
      busy = build_deal.tap { |deal| deal.update!(last_activity_at: 1.hour.ago) }

      expect(described_class.sorted_by('last_activity_at_asc')).to eq([never, idle, busy])
    end

    it 'orders by value' do
      small = build_deal(value: 100)
      big = build_deal(value: 2500)

      expect(described_class.sorted_by('value_desc')).to eq([big, small])
      expect(described_class.sorted_by('value_asc')).to eq([small, big])
    end

    it 'follows the saved position for manual' do
      first = build_deal
      second = build_deal
      second.update!(position: first.position - 10)

      expect(described_class.sorted_by('manual')).to eq([second, first])
    end

    it 'falls back to the recent activity order for an unknown key' do
      idle = build_deal.tap { |deal| deal.update!(last_activity_at: 5.days.ago) }
      busy = build_deal.tap { |deal| deal.update!(last_activity_at: 1.hour.ago) }

      expect(described_class.sorted_by('unknown')).to eq([busy, idle])
    end
  end

  describe 'manual position' do
    let(:gap) { DealPositioning::POSITION_GAP }

    def stage_order(stage)
      described_class.where(stage_id: stage.id).sorted_by('manual').to_a
    end

    it 'puts a new deal on top of its stage' do
      older = build_deal
      newer = build_deal

      expect(newer.position).to eq(older.position - gap)
      expect(stage_order(entry_stage)).to eq([newer, older])
    end

    it 'puts a deal on top of the stage it enters' do
      waiting = build_deal(stage: active_stage)
      arriving = build_deal

      arriving.update!(stage: active_stage)

      expect(stage_order(active_stage)).to eq([arriving, waiting])
    end

    it 'drops a deal between its neighbours' do
      bottom = build_deal(stage: active_stage)
      top = build_deal(stage: active_stage)
      deal = build_deal

      expect { deal.move_to_stage!(active_stage, previous_deal: top, next_deal: bottom) }
        .not_to(change { bottom.reload.position })
      expect(stage_order(active_stage)).to eq([top, deal, bottom])
    end

    it 'moves the lower deals down when the neighbours have no gap left' do
      bottom = build_deal(stage: active_stage)
      top = build_deal(stage: active_stage)
      bottom.update!(position: top.position + 1)
      deal = build_deal

      deal.move_to_stage!(active_stage, previous_deal: top, next_deal: bottom)

      expect(stage_order(active_stage)).to eq([top, deal, bottom])
    end

    # Antes do backfill, todos os negocios estavam na posicao 0.
    it 'keeps the tie order when the neighbours share a position' do
      top = build_deal(stage: active_stage)
      bottom = build_deal(stage: active_stage)
      [top, bottom].each { |neighbour| neighbour.update!(position: 0) }
      deal = build_deal

      deal.move_to_stage!(active_stage, previous_deal: top, next_deal: bottom)

      expect(stage_order(active_stage)).to eq([top, deal, bottom])
    end

    it 'drops a deal at the bottom or at the top of the stage' do
      only = build_deal(stage: active_stage)
      last = build_deal
      first = build_deal

      last.move_to_stage!(active_stage, previous_deal: only)
      first.move_to_stage!(active_stage, next_deal: only)

      expect(stage_order(active_stage)).to eq([first, only, last])
    end

    # Reordenar nao e atividade: nao tira o negocio da estagnacao nem avisa
    # webhooks e automacoes.
    it 'reorders inside the same stage without counting as activity' do
      bottom = build_deal
      top = build_deal
      deal = build_deal
      deal.update!(last_activity_at: 5.days.ago)
      events = []
      allow(Rails.configuration.dispatcher).to receive(:dispatch) { |name, *| events << name }

      expect { deal.move_to_stage!(entry_stage, previous_deal: top, next_deal: bottom) }
        .not_to(change { deal.reload.last_activity_at })
      expect(stage_order(entry_stage)).to eq([top, deal, bottom])
      expect(events).to be_empty
    end
  end
end
