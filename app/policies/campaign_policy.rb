class CampaignPolicy < ApplicationPolicy
  def index?
    @account_user.administrator?
  end

  def update?
    @account_user.administrator?
  end

  def show?
    @account_user.administrator?
  end

  def create?
    @account_user.administrator?
  end

  def destroy?
    @account_user.administrator?
  end

  def audience_estimate?
    @account_user.administrator?
  end

  # An administrator sees every campaign; anyone else allowed in only sees the campaigns they created.
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope if account_user.administrator?

      scope.where(created_by_id: user.id)
    end
  end
end

CampaignPolicy.prepend_mod_with('CampaignPolicy')
