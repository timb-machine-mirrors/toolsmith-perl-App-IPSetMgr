#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## This is a base class for any modules used as
##
##  * Supplier
##  * Command
##  * Consumer
##
## modules.
##
#################################################################
#################################################################

package App::IPSetMgr::base;

$App::IPSetMgr::base::VERSION = '1.0';

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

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
            # main MUST be present on init
            'main'      => undef,
            'verbose'   => 0,
            'debug'     => 0,

            }
            );

    # We handle object creation failure here as a
    # systemic failure and exit with stacetrace
    # Sub-classes need not worry about this
    # and can rely on a valid $self
    if ( ! $self || ! $self->main )
    {
        # Late load since this shouldn't happen
        use Devel::StackTrace;
        my $trace = Devel::StackTrace->new->as_string;
        print STDERR "No main reference supplied during object creation - $class\n\n$trace\n";
        exit 1;
        # Never returns
    }

#   Command modules can install commands in the main object
#
#   $self->main->add_command_handlers( $self,
#       {
#       # add commands as paired "command" => "method",
#       } );
#
#   # And also install command line options
#
#   $self->main->AddOptions( {
#       'mycmdlineopt=s'     => undef,
#        } );

    return $self;
}

#################################################################
#################################################################
##
## Some elements are always retrieved from the parent
## Basic properties are read only.
## Overidding this should be done with care.


## 
sub interactive { my $self = shift; return $self->main->interactive; }
sub dbh         { my $self = shift; return $self->main->dbh; }
sub filename    { my $self = shift; return $self->main->filename; }
sub apply       { my $self = shift; return $self->main->apply; }
sub remove      { my $self = shift; return $self->main->remove; }
sub source      { my $self = shift; return $self->main->source; }
sub format      { my $self = shift; return $self->main->format; }

## common methods we should use in the parent
sub fail        { my $self = shift; return $self->main->fail(@_); }
sub require_valid_setname { my $self = shift; return $self->main->require_valid_setname(@_); }
sub print       { my $self = shift; return $self->main->print(@_); }
sub newtimer    { my $self = shift; return $self->main->newtimer(@_); }
sub endtimer    { my $self = shift; return $self->main->endtimer(@_); }


#################################################################
#################################################################

sub
Dump
{
    # We have a standard Dump routine rather that use a direct Dumper
    # This allows us to filter out the 'main' reference during dump
    # which would otherwise cause it to output details of our parent
    # and every child object it has
    my $self = shift;
    my $d = Data::Dumper->new([$self], [ref($self)]);
    $d->Indent( 2 );
    $d->Sortkeys( sub { my $h = shift; return [ sort grep { !/^main$/} keys %$h ]; } );
    return $d->Dump;
}

sub
validate_params
{
    my $self = shift;

    ## Validate anything needed before we try and run
    return 1;
}

sub
preflight_check
{
    my $self = shift;

    ## Is run for every module in Command
    return 1;
}

sub
reload
{
    my $self = shift;
    # all commands, sets, providers and consumers
    # are expected to handle a reload op.
}


#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::base> - base class for all commands, inputs and outputs

=head1 VERSION

version 1.0

=cut

#################################################################
## vi: sw=4 et
#################################################################
