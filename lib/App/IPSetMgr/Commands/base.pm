#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for ASN specifics
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::base;

$App::IPSetMgr::Commands::base::VERSION = '1.0';

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

#use Data::Dumper;
#$Data::Dumper::Indent = 1;
#$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
            {
            # For access to parent properties/methods (like dbh)
            # MUST be present on init
            'main'      => undef,
            'verbose'   => 0,
            'debug'     => 0,

            }
            );

    return undef
        if ! $self->main;

#   # And install command handled
#   $self->main->add_command_handlers( $self,
#       {
#       # add commands as paired "command" => "method",
#       } );

    return $self;
}

#################################################################
#################################################################
##
## Some elements are always retrieved from the parent

sub interactive { my $self = shift; return $self->main->interactive(@_); }
sub dbh         { my $self = shift; return $self->main->dbh(@_); }
sub filename    { my $self = shift; return $self->main->filename(@_); }
sub queue       { my $self = shift; return $self->main->queue(@_); }
sub remove      { my $self = shift; return $self->main->remove(@_); }
sub apply       { my $self = shift; return $self->main->apply(@_); }
sub fetch_queue { my $self = shift; return $self->main->fetch_queue(@_); }
sub require_valid_setname { my $self = shift; return $self->main->require_valid_setname(@_); }


#################################################################
#################################################################

sub
Dump
{
    my $self = shift;
    my $d = Data::Dumper->new([$self], ['Input']);
    $d->Indent( 2 );
    $d->Sortkeys( sub { my $h = shift; return [ sort grep { !/^main$/} keys %$h ]; } );
    return $d->Dump;
}

sub
preflight_check
{
    my $self = shift;

    ## Validate anything needed before we try and run
}


#################################################################
#################################################################
##
##


#################################################################
#################################################################
##
##


1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Command::base> - base class for additional commands

=head1 VERSION

version 1.0

=cut

#################################################################
## vi: sw=4 et
#################################################################
