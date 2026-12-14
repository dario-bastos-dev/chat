# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261204165709_backfill_deal_positions.rb')

RSpec.describe BackfillDealPositions do
  let(:account) { create(:account) }
  let(:pipeline) { create(:pipeline, :with_stages, account: account) }
  let(:stages) { pipeline.stages.ordered.to_a }
  let(:contact) { create(:contact, account: account) }

  def legacy_deal(stage, created_at)
    create(:deal, account: account, pipeline: pipeline, stage: stage, contact: contact, created_at: created_at)
  end

  def positions(stage)
    Deal.where(stage_id: stage.id).sorted_by('manual').pluck(:title, :position)
  end

  def run_migration
    # Antes da migration todos os negocios estavam na posicao 0.
    Deal.update_all(position: 0) # rubocop:disable Rails/SkipsModelValidations
    ActiveRecord::Migration.suppress_messages { described_class.new.up }
  end

  it 'keeps the order the team already saw: the newest deal on top, spaced by 1024' do
    oldest = legacy_deal(stages[0], 3.days.ago)
    newest = legacy_deal(stages[0], 1.hour.ago)
    middle = legacy_deal(stages[0], 1.day.ago)

    run_migration

    expect(positions(stages[0])).to eq([[newest.title, 0], [middle.title, 1024], [oldest.title, 2048]])
  end

  it 'numbers every stage on its own' do
    first_stage = legacy_deal(stages[0], 1.day.ago)
    second_stage = legacy_deal(stages[1], 2.days.ago)

    run_migration

    expect(positions(stages[0])).to eq([[first_stage.title, 0]])
    expect(positions(stages[1])).to eq([[second_stage.title, 0]])
  end

  # Import e automacao criam negocios no mesmo instante: o id maior fica acima.
  it 'breaks a created_at tie by id, the newest id on top' do
    created_at = 1.day.ago
    lower_id = legacy_deal(stages[0], created_at)
    higher_id = legacy_deal(stages[0], created_at)

    run_migration

    expect(positions(stages[0]).map(&:first)).to eq([higher_id.title, lower_id.title])
  end
end
