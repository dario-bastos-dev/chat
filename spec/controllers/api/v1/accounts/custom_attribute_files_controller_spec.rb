require 'rails_helper'

RSpec.describe 'Api::V1::Accounts::CustomAttributeFilesController', type: :request do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }
  let(:file) { fixture_file_upload(Rails.root.join('spec/assets/avatar.png'), 'image/png') }
  let(:upload_url) { "/api/v1/accounts/#{account.id}/custom_attribute_files" }

  describe 'POST /api/v1/accounts/:account_id/custom_attribute_files' do
    it 'uploads the file tagged with the account' do
      post upload_url, headers: user.create_new_auth_token, params: { attachment: file }

      expect(response).to have_http_status(:success)
      blob = ActiveStorage::Blob.find_signed(response.parsed_body['blob_id'])
      expect(response.parsed_body['file_url']).to be_present
      expect(blob.metadata[CustomAttributeFiles::BLOB_ACCOUNT_KEY]).to eq(account.id)
    end

    it 'rejects an unauthenticated request' do
      post upload_url, params: { attachment: file }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'rejects a user from another account' do
      other_user = create(:user, account: create(:account))

      post upload_url, headers: other_user.create_new_auth_token, params: { attachment: file }

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
