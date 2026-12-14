require 'rails_helper'

RSpec.describe 'Pipelines API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:colleague) { create(:user, account: account, role: :agent) }
  let(:pipeline) { create(:pipeline, :with_stages, account: account) }
  let(:stage) { pipeline.stages.find_by(stage_type: 'active') }
  let(:contact) { create(:contact, account: account) }
  let(:board_path) { "/api/v1/accounts/#{account.id}/pipelines/#{pipeline.id}/board" }

  describe 'GET /api/v1/accounts/{account.id}/pipelines/{id}/board' do
    before do
      create(:deal, account: account, contact: contact, pipeline: pipeline, stage: stage, assignee: agent)
      create(:deal, account: account, contact: contact, pipeline: pipeline, stage: stage, assignee: colleague)
    end

    it 'lists the assignees of every deal for an administrator' do
      get board_path, headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body['assignees'].pluck('id')).to contain_exactly(agent.id, colleague.id)
    end

    # O board de um agente comum so tem os negocios dele e os sem responsavel;
    # oferecer um colega no filtro sempre levaria a um board vazio.
    it 'lists only the assignees an agent can see' do
      get board_path, headers: agent.create_new_auth_token, as: :json

      expect(response.parsed_body['assignees'].pluck('id')).to eq([agent.id])
    end

    it 'flags when unassigned deals are visible' do
      create(:deal, account: account, contact: contact, pipeline: pipeline, stage: stage, assignee: nil)

      get board_path, headers: admin.create_new_auth_token, as: :json

      expect(response.parsed_body['has_unassigned']).to be(true)
    end

    it 'does not flag unassigned deals when there are none' do
      get board_path, headers: admin.create_new_auth_token, as: :json

      expect(response.parsed_body['has_unassigned']).to be(false)
    end

    # Com a lista calculada sobre o board filtrado, escolher um responsavel
    # sumiria com todos os outros do seletor.
    it 'keeps the full list while the board is filtered by one assignee' do
      get board_path, params: { assignee_id: agent.id }, headers: admin.create_new_auth_token, as: :json

      expect(response.parsed_body['assignees'].pluck('id')).to contain_exactly(agent.id, colleague.id)
    end
  end

  describe 'PATCH /api/v1/accounts/{account.id}/pipelines/{id}' do
    let(:pipeline_path) { "/api/v1/accounts/#{account.id}/pipelines/#{pipeline.id}" }
    let(:first_stage) { pipeline.stages.find_by(stage_type: 'not_started') }
    let(:done_stage) { pipeline.stages.find_by(stage_type: 'done') }
    let(:closed_stage) { pipeline.stages.find_by(stage_type: 'closed') }

    it 'saves the new order of the stages' do
      second_active_stage = create(:stage, pipeline: pipeline, stage_type: 'active', position: 5)
      new_order = [first_stage, second_active_stage, stage, done_stage, closed_stage]
      stages_attributes = new_order.each_with_index.map { |item, index| { id: item.id, position: index + 1 } }

      patch pipeline_path, params: { pipeline: { stages_attributes: stages_attributes } },
                           headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(pipeline.stages.reload.pluck(:id, :position)).to eq(new_order.map(&:id).zip(1..5))
    end

    it 'deletes a removed stage and closes the gap in the order' do
      stages_attributes = [
        { id: first_stage.id, position: 1 },
        { id: done_stage.id, position: 2 },
        { id: closed_stage.id, position: 3 },
        { id: stage.id, _destroy: true }
      ]

      patch pipeline_path, params: { pipeline: { stages_attributes: stages_attributes } },
                           headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body['stages'].pluck('id')).to eq([first_stage.id, done_stage.id, closed_stage.id])
      expect(pipeline.stages.reload.pluck(:id, :position)).to eq([[first_stage.id, 1], [done_stage.id, 2], [closed_stage.id, 3]])
    end

    it 'rejects removing a stage that has deals and changes nothing' do
      create(:deal, account: account, contact: contact, pipeline: pipeline, stage: stage, status: 'won')
      original_stages = pipeline.stages.reload.pluck(:id, :position)
      stages_attributes = [{ id: first_stage.id, position: 1 }, { id: stage.id, _destroy: true }]

      patch pipeline_path, params: { pipeline: { name: 'Renamed', stages_attributes: stages_attributes } },
                           headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('errors.crm.pipelines.stage_has_deals', stage: stage.name))
      expect(pipeline.reload.name).not_to eq('Renamed')
      expect(pipeline.stages.reload.pluck(:id, :position)).to eq(original_stages)
    end
  end
end
