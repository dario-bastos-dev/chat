# A file custom attribute keeps the uploaded blob's signed id in its value instead of attaching the
# blob to the record, so the record purges the blob itself once its custom attributes stop holding it.
module CustomAttributeFiles
  extend ActiveSupport::Concern

  # Blob metadata key set by Api::V1::Accounts::CustomAttributeFilesController. Only blobs uploaded for
  # the record's own account through that endpoint are purged, never a blob whose signed id was
  # copied into a value from elsewhere (a message attachment or a help center image, for instance).
  BLOB_ACCOUNT_KEY = 'custom_attribute_account_id'.freeze

  included do
    after_update_commit :purge_removed_custom_attribute_files, if: :saved_change_to_custom_attributes?
    after_destroy_commit :purge_custom_attribute_files
  end

  private

  def purge_removed_custom_attribute_files
    previous_attributes, current_attributes = saved_change_to_custom_attributes
    removed_ids = custom_attribute_file_ids(previous_attributes) - custom_attribute_file_ids(current_attributes)
    purge_custom_attribute_file_blobs(removed_ids)
  end

  def purge_custom_attribute_files
    purge_custom_attribute_file_blobs(custom_attribute_file_ids(custom_attributes))
  end

  def custom_attribute_file_ids(attributes)
    values = attributes.as_json
    return [] unless values.is_a?(Hash)

    values.values.filter_map do |value|
      value['blob_id'] if value.is_a?(Hash) && value['blob_id'].is_a?(String)
    end.uniq
  end

  def purge_custom_attribute_file_blobs(signed_ids)
    signed_ids.each do |signed_id|
      blob = ActiveStorage::Blob.find_signed(signed_id)
      blob.purge_later if blob && blob.metadata[BLOB_ACCOUNT_KEY] == account_id
    end
  end
end
