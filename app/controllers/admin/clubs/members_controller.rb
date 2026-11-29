class Admin::Clubs::MembersController < Admin::Clubs::BaseController
  def index
    @users = @foreign_club.members.includes(:club_memberships).order(:deactivated_at, :name)
  end

  def new
    @user = User.new
  end

  def edit
    @user = @foreign_club.members.find(params[:id])
    @membership = membership_for(@user)
  end

  def update
    @user = @foreign_club.members.find(params[:id])
    @membership = membership_for(@user)
    # The name, email and heat map state save together or not at all.
    saved = ActiveRecord::Base.transaction do
      (@user.update(edit_params) && @membership.update(membership_params)).tap { |ok| raise ActiveRecord::Rollback unless ok }
    end
    if saved
      redirect_to admin_club_members_path(@foreign_club), notice: "#{@user.name} updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def create
    @user = User.new(user_params.except(:role))
    role_for_membership = user_params[:role].presence || "member"
    saved = false
    begin
      ActiveRecord::Base.transaction do
        @user.save!
        ClubMembership.create!(user: @user, club: @foreign_club, role: role_for_membership)
      end
      saved = true
    rescue ActiveRecord::RecordInvalid
      # falls through with saved=false; AR rolled back the user INSERT.
    end
    if saved
      token = SignInToken.issue!(user: @user, club: @foreign_club, ttl: 7.days, issued_by: current_user)
      InvitationMailer.welcome(token).deliver_later
      redirect_to admin_clubs_path, notice: "Invite sent to #{@user.email} for #{@foreign_club.name}."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def issue_code
    member = @foreign_club.members.active.find(params[:id])
    token = SignInToken.issue_code!(user: member, club: @foreign_club, issued_by: current_user)
    flash[:code] = token.token
    redirect_to code_admin_club_member_path(@foreign_club, member), status: :see_other
  end

  def code
    @member = @foreign_club.members.active.find(params[:id])
    @code = flash[:code]
    redirect_to admin_club_members_path(@foreign_club) and return unless @code
  end

  private

  def user_params
    params.require(:user).permit(:name, :email, :role)
  end

  def edit_params
    params.require(:user).permit(:name, :email)
  end

  def membership_for(user)
    user.club_memberships.find_by!(club_id: @foreign_club.id)
  end

  # Only the heat map state; only a site admin reaches this controller. A
  # request that leaves it out changes nothing. The form also posts the state
  # it was showing: if the admin did not change it, it is not applied, so a
  # form left open while the member opted out cannot quietly put them back on
  # the map when the admin saves a name or email.
  def membership_params
    attrs = params[:membership]
    return {} unless attrs.is_a?(ActionController::Parameters)

    state = attrs[:heat_map_participation]
    return {} unless state.is_a?(String) && state.present? && state != attrs[:heat_map_participation_was]

    { heat_map_participation: state }
  end
end
