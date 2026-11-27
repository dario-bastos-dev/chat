require 'rails_helper'

shared_examples_for 'a record holding custom attribute files' do |factory|
  let(:account) { create(:account) }
  let(:record) { create(factory, account: account) }

  def upload_blob(account_id: account.id)
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new('document'),
      filename: 'rg.pdf',
      content_type: 'application/pdf',
      metadata: { CustomAttributeFiles::BLOB_ACCOUNT_KEY => account_id }
    )
  end

  def file_value(blob)
    { 'file_url' => "https://example.com/#{blob.filename}", 'file_name' => blob.filename.to_s, 'blob_id' => blob.signed_id }
  end

  it 'purges the file a file attribute stops holding when it is cleared' do
    blob = upload_blob
    record.update!(custom_attributes: { 'identity_document' => file_value(blob), 'notes' => 'vip' })

    expect { record.update!(custom_attributes: { 'notes' => 'vip' }) }
      .to have_enqueued_job(ActiveStorage::PurgeJob).with(blob)
  end

  it 'purges the replaced file only' do
    previous_blob = upload_blob
    new_blob = upload_blob
    record.update!(custom_attributes: { 'identity_document' => file_value(previous_blob) })

    record.update!(custom_attributes: { 'identity_document' => file_value(new_blob) })

    expect(ActiveStorage::PurgeJob).to have_been_enqueued.with(previous_blob)
    expect(ActiveStorage::PurgeJob).not_to have_been_enqueued.with(new_blob)
  end

  it 'keeps the file when other attributes change' do
    blob = upload_blob
    record.update!(custom_attributes: { 'identity_document' => file_value(blob) })

    expect { record.update!(custom_attributes: { 'identity_document' => file_value(blob), 'notes' => 'vip' }) }
      .not_to have_enqueued_job(ActiveStorage::PurgeJob)
  end

  it 'purges the files it holds when it is destroyed' do
    blob = upload_blob
    record.update!(custom_attributes: { 'identity_document' => file_value(blob) })

    expect { record.destroy! }.to have_enqueued_job(ActiveStorage::PurgeJob).with(blob)
  end

  it 'does not purge a blob uploaded for another account' do
    blob = upload_blob(account_id: create(:account).id)
    record.update!(custom_attributes: { 'identity_document' => file_value(blob) })

    expect { record.update!(custom_attributes: {}) }.not_to have_enqueued_job(ActiveStorage::PurgeJob)
  end

  it 'does not purge a blob that was not uploaded for a file attribute' do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('image'), filename: 'article.png', content_type: 'image/png')
    record.update!(custom_attributes: { 'identity_document' => file_value(blob) })

    expect { record.update!(custom_attributes: {}) }.not_to have_enqueued_job(ActiveStorage::PurgeJob)
  end
end

RSpec.describe CustomAttributeFiles do
  it_behaves_like 'a record holding custom attribute files', :contact
  it_behaves_like 'a record holding custom attribute files', :conversation
  it_behaves_like 'a record holding custom attribute files', :deal
  it_behaves_like 'a record holding custom attribute files', :company
end
