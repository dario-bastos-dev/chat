# Uploads the file of a file custom attribute. It behaves like the generic upload endpoint, but tags
# the blob with the account so the record holding it can purge it later (see CustomAttributeFiles).
class Api::V1::Accounts::CustomAttributeFilesController < Api::V1::Accounts::UploadController
  private

  def create_and_save_blob(io, filename, content_type)
    ActiveStorage::Blob.create_and_upload!(
      io: io,
      filename: filename,
      content_type: content_type,
      metadata: { CustomAttributeFiles::BLOB_ACCOUNT_KEY => Current.account.id }
    )
  end
end
